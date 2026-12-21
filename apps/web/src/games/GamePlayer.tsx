'use client';

import { useEffect, useMemo, useState } from "react";
import type { GameAnswers, GamePlayerProps, GameStartPayload, GameSubmissionResult } from "./types";

type Phase = "setup" | "play" | "score" | "result";
type ChoiceRow = Record<string, unknown>;
const EMPTY_CHALLENGE: Readonly<Record<string, unknown>> = {};

function strings(value: unknown): string[] {
  return Array.isArray(value) ? value.map((item) => String(item)) : [];
}
function records(value: unknown): ChoiceRow[] {
  return Array.isArray(value)
    ? value.filter((item): item is ChoiceRow => Boolean(item) && typeof item === "object" && !Array.isArray(item))
    : [];
}
function text(value: unknown, fallback = ""): string {
  return typeof value === "string" ? value : fallback;
}
function changedLabels(sceneA: string[], sceneB: string[]): string[] {
  const labels = new Set<string>();
  const count = Math.max(sceneA.length, sceneB.length);
  for (let index = 0; index < count; index += 1) {
    const left = sceneA[index] ?? "";
    const right = sceneB[index] ?? "";
    if (left === right) continue;
    const leftWords = left.toLowerCase().split(/\\s+/);
    const rightWords = right.toLowerCase().split(/\\s+/);
    const common = leftWords.filter((word) => rightWords.includes(word));
    labels.add(common.length ? common.slice(-2).join(" ") : "item " + (index + 1));
  }
  return [...labels];
}
function initialOrder(challenge: Readonly<Record<string, unknown>>): string[] {
  const values = strings(challenge.items ?? challenge.steps ?? challenge.stops ?? challenge.tasks);
  if (values.length) return values;
  const switches = records(challenge.switches);
  if (switches.length) return switches.map((item, index) => String(item.id ?? item.label ?? index + 1));
  const people = records(challenge.people);
  if (people.length) return people.map((item) => String(item.name ?? ""));
  return [];
}

export default function GamePlayer({ game, onStartAttempt, onSubmitAttempt, onRecordAction }: GamePlayerProps) {
  const [phase, setPhase] = useState<Phase>("setup");
  const [challenge, setChallenge] = useState<Readonly<Record<string, unknown>>>(EMPTY_CHALLENGE);
  const [attemptId, setAttemptId] = useState<string | null>(null);
  const [serverDeadline, setServerDeadline] = useState<string | null>(null);
  const [serverStartedAt, setServerStartedAt] = useState<string | null>(null);
  const [answers, setAnswers] = useState<GameAnswers>({});
  const [order, setOrder] = useState<string[]>([]);
  const [memoryPhase, setMemoryPhase] = useState<"show" | "recall">("show");
  const [secondsLeft, setSecondsLeft] = useState(0);
  const [result, setResult] = useState<GameSubmissionResult | null>(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [lastTap, setLastTap] = useState("");
  const [pendingTapId, setPendingTapId] = useState<string | null>(null);

  const questions = useMemo(() => records(challenge.questions), [challenge]);
  const sceneA = useMemo(() => strings(challenge.scene_a), [challenge]);
  const sceneB = useMemo(() => strings(challenge.scene_b), [challenge]);
  const differences = useMemo(() => changedLabels(sceneA, sceneB), [sceneA, sceneB]);
  const signals = useMemo(() => strings(challenge.signals), [challenge]);
  const categories = useMemo(() => strings(challenge.categories), [challenge]);
  const pattern = useMemo(() => strings(challenge.pattern), [challenge]);

  useEffect(() => {
    if (phase !== "play" || !serverDeadline) return;
    const update = () => setSecondsLeft(Math.max(0, Math.ceil((Date.parse(serverDeadline) - Date.now()) / 1000)));
    update();
    const timer = window.setInterval(update, 1000);
    return () => window.clearInterval(timer);
  }, [phase, serverDeadline]);

  useEffect(() => {
    if (phase !== "play" || game.engineKey !== "memory" || memoryPhase !== "show") return;
    const displaySeconds = typeof challenge.display_seconds === "number" ? challenge.display_seconds : 7;
    const timer = window.setTimeout(() => {
      setOrder((current) => current.length > 1 ? [...current.slice(1), current[0]] : current);
      setMemoryPhase("recall");
    }, Math.max(3, Math.min(displaySeconds, 15)) * 1000);
    return () => window.clearTimeout(timer);
  }, [phase, game.engineKey, memoryPhase, challenge]);

  function setAnswer(key: string, value: unknown) {
    setAnswers((current) => ({ ...current, [key]: value }));
  }
  function moveItem(index: number, direction: -1 | 1) {
    setOrder((current) => {
      const target = index + direction;
      if (target < 0 || target >= current.length) return current;
      const next = [...current];
      [next[index], next[target]] = [next[target], next[index]];
      return next;
    });
  }
  async function startPlaying() {
    setBusy(true);
    setError("");
    try {
      const started: GameStartPayload = await onStartAttempt();
      if (started.attemptStatus !== "started") {
        throw new Error("This game attempt has already been used.");
      }
      setChallenge(started.challenge);
      setAttemptId(started.attemptId);
      setServerStartedAt(started.serverStartedAt);
      setServerDeadline(started.serverDeadline);
      setOrder(initialOrder(started.challenge));
      setAnswers({});
      setMemoryPhase("show");
      setPhase("play");
    } catch (cause) {
      setError(cause instanceof Error ? cause.message : "The game could not start. Please try again.");
    } finally {
      setBusy(false);
    }
  }
  async function submit() {
    if (!attemptId) return;
    setBusy(true);
    setError("");
    setPhase("score");
    try {
      const payload: GameAnswers = { ...answers };
      if (game.engineKey === "memory" || game.engineKey === "logic-grid") payload.order = order;
      if (game.engineKey === "route-planning") payload.route = order;
      if (game.engineKey === "queue-logic") payload.queue = order;
      if (game.engineKey === "prioritisation") payload.order = order;
      const saved = await onSubmitAttempt(attemptId, payload);
      setResult(saved);
      setPhase("result");
    } catch (cause) {
      setError(cause instanceof Error ? cause.message : "Your answers could not be submitted. Try again.");
      setPhase("play");
    } finally {
      setBusy(false);
    }
  }
  async function tapSignal() {
    if (!onRecordAction || !attemptId || busy) return;
    setBusy(true);
    setError("");
    const clientActionId = pendingTapId ?? crypto.randomUUID();
    setPendingTapId(clientActionId);
    try {
      const action = await onRecordAction(attemptId, clientActionId);
      const label = signals[action.signal_index] ?? "Signal " + (action.signal_index + 1);
      setLastTap("Tap recorded at " + label + ". The server checks the timing.");
      setPendingTapId(null);
    } catch (cause) {
      setError(cause instanceof Error ? cause.message : "Tap could not be recorded.");
    } finally {
      setBusy(false);
    }
  }

  const activeSignal = signals.length && serverStartedAt && Number.isFinite(Date.parse(serverStartedAt))
    ? signals[Math.floor(Math.max(0, Date.now() - Date.parse(serverStartedAt)) / 5000) % signals.length]
    : "";

  if (phase === "result" && result) {
    return (
      <main className="mx-auto flex w-full max-w-md flex-col gap-4 p-4" aria-live="polite">
        <p className="text-xs font-bold uppercase tracking-widest">Game result</p>
        <h1 className="text-2xl font-black">{game.title}</h1>
        <p className="rounded-2xl border p-5 text-center">
          <span className="block text-sm text-neutral-600">Server-checked score</span>
          <strong className="text-4xl">{result.score}</strong>
        </p>
        <p className="text-sm text-neutral-600">Your result has been recorded by Gist House.</p>
      </main>
    );
  }

  return (
    <main className="mx-auto flex min-h-[70svh] w-full max-w-md flex-col gap-4 p-4">
      <header className="flex items-start justify-between gap-3">
        <div>
          <p className="text-xs font-bold uppercase tracking-widest">Gist House game</p>
          <h1 className="text-2xl font-black">{game.title}</h1>
        </div>
        {phase === "play" && (
          <span className="rounded-full border px-3 py-2 text-sm font-bold tabular-nums" aria-live="off">
            {Math.floor(secondsLeft / 60)}:{String(secondsLeft % 60).padStart(2, "0")}
          </span>
        )}
      </header>

      {phase === "setup" && (
        <section className="flex flex-1 flex-col gap-4">
          <p className="rounded-xl bg-neutral-100 p-4 text-sm">{game.instructions}</p>
          <p className="text-sm text-neutral-600">You have one attempt. Your time and score are checked on the server.</p>
          {error && <p role="alert" className="text-sm text-red-700">{error}</p>}
          <button type="button" onClick={startPlaying} disabled={busy} className="mt-auto min-h-14 rounded-xl bg-black p-4 font-bold text-white disabled:opacity-50">
            {busy ? "Starting…" : "Start game"}
          </button>
        </section>
      )}

      {phase === "play" && (
        <section className="flex flex-1 flex-col gap-4">
          <p className="text-sm font-semibold">{text(challenge.prompt, game.instructions)}</p>

          {(game.engineKey === "trivia" || game.engineKey === "quick-maths" || game.engineKey === "price-check") && (
            <div className="grid gap-3">
              {questions.map((question, index) => {
                const id = String(question.id ?? "q" + (index + 1));
                const numeric = game.engineKey === "quick-maths" || (game.engineKey === "price-check" && !String(question.prompt ?? "").toLowerCase().includes("which"));
                return (
                  <label key={id} className="grid gap-2 rounded-xl border p-3 text-sm">
                    <span className="font-semibold">{String(question.prompt ?? "Your answer")}</span>
                    <input
                      inputMode={numeric ? "decimal" : "text"}
                      value={String(answers[id] ?? "")}
                      onChange={(event) => setAnswer(id, numeric ? Number(event.target.value) : event.target.value)}
                      className="min-h-12 rounded-lg border px-3 text-base"
                      aria-label={"Answer " + (index + 1)}
                    />
                  </label>
                );
              })}
            </div>
          )}

          {game.engineKey === "spot-difference" && (
            <div className="grid gap-3">
              <div className="grid grid-cols-2 gap-2">
                <div className="rounded-xl border p-3"><b className="text-xs">SCENE A</b>{sceneA.map((item, index) => <p key={index} className="py-1 text-sm">{item}</p>)}</div>
                <div className="rounded-xl border p-3"><b className="text-xs">SCENE B</b>{sceneB.map((item, index) => <p key={index} className="py-1 text-sm">{item}</p>)}</div>
              </div>
              <p className="text-sm font-semibold">Select what changed:</p>
              {differences.map((item) => {
                const selected = Array.isArray(answers.differences) && answers.differences.includes(item);
                const selectedValues = Array.isArray(answers.differences) ? answers.differences as string[] : [];
                return <button key={item} type="button" onClick={() => setAnswer("differences", selected ? selectedValues.filter((value) => value !== item) : [...selectedValues, item])} className={"min-h-12 rounded-xl border p-3 text-left " + (selected ? "border-black bg-neutral-100" : "")}>{selected ? "✓ " : ""}{item}</button>;
              })}
            </div>
          )}

          {(game.engineKey === "memory" || game.engineKey === "logic-grid" || game.engineKey === "route-planning" || game.engineKey === "queue-logic" || game.engineKey === "prioritisation") && (
            <div className="grid gap-2">
              <p className="text-sm font-semibold">
                {game.engineKey === "memory" && memoryPhase === "show" ? "Memorise this order before the items are mixed." : "Put these in the correct order. Use the arrows to move an item."}
              </p>
              {order.map((item, index) => {
                const switchRow = records(challenge.switches).find((row) => String(row.id ?? row.label) === item);
                const personRow = records(challenge.people).find((row) => String(row.name ?? "") === item);
                const display = switchRow ? String(switchRow.label ?? item) : personRow ? item + " (ticket " + String(personRow.ticket ?? "?") + ")" : item;
                return (
                  <div key={item} className="flex min-h-12 items-center gap-2 rounded-xl border p-2">
                    <span className="min-w-0 flex-1 text-sm">{index + 1}. {display}</span>
                    {!(game.engineKey === "memory" && memoryPhase === "show") && <>
                      <button type="button" aria-label={"Move " + item + " up"} disabled={index === 0} onClick={() => moveItem(index, -1)} className="min-h-10 min-w-10 rounded-lg border disabled:opacity-30">↑</button>
                      <button type="button" aria-label={"Move " + item + " down"} disabled={index === order.length - 1} onClick={() => moveItem(index, 1)} className="min-h-10 min-w-10 rounded-lg border disabled:opacity-30">↓</button>
                    </>}
                  </div>
                );
              })}
            </div>
          )}

          {(game.engineKey === "sequence" || game.engineKey === "pattern" || game.engineKey === "pattern-match") && (
            <div className="grid gap-3">
              <div className="flex flex-wrap gap-2">{pattern.map((item, index) => <span key={index} className="rounded-lg border px-3 py-2 text-sm font-semibold">{item}</span>)}</div>
              <label className="grid gap-2 text-sm font-semibold">What comes next?
                <select value={String(answers.next ?? "")} onChange={(event) => setAnswer("next", event.target.value)} className="min-h-12 rounded-lg border px-3 text-base">
                  <option value="">Choose an answer</option>
                  {[...new Set([...pattern, "red", "yellow", "green", "blue", "gold"])].map((item) => <option key={item} value={item}>{item}</option>)}
                </select>
              </label>
            </div>
          )}

          {game.engineKey === "sorting" && (
            <div className="grid gap-3">
              {strings(challenge.items).map((item) => (
                <label key={item} className="grid grid-cols-[1fr_1fr] items-center gap-2 rounded-xl border p-3 text-sm">
                  <span className="font-semibold">{item}</span>
                  <select value={String(answers[item] ?? "")} onChange={(event) => setAnswer(item, event.target.value)} className="min-h-11 rounded-lg border px-2">
                    <option value="">Choose</option>{categories.map((category) => <option key={category} value={category}>{category}</option>)}
                  </select>
                </label>
              ))}
            </div>
          )}

          {game.engineKey === "speed-tap" && (
            <div className="grid gap-3 rounded-2xl border p-4 text-center">
              <p className="text-sm">{text(challenge.instruction, "Watch the signal and tap when instructed.")}</p>
              <div className="rounded-xl bg-neutral-100 p-6 text-2xl font-black" aria-live="off">{activeSignal || "Watch the signal"}</div>
              <button type="button" onClick={tapSignal} disabled={!onRecordAction || busy} className="min-h-16 rounded-xl bg-black text-lg font-bold text-white disabled:opacity-50">TAP NOW</button>
              <p className="text-xs text-neutral-600">Tap timing and signal index are checked by the server.</p>
              {lastTap && <p className="text-sm">{lastTap}</p>}
            </div>
          )}

          {error && <p role="alert" className="text-sm text-red-700">{error}</p>}
          <button type="button" onClick={submit} disabled={busy || secondsLeft <= 0} className="mt-auto min-h-14 rounded-xl bg-black p-4 font-bold text-white disabled:opacity-50">
            {busy ? "Checking your answers…" : "Submit answers"}
          </button>
          {secondsLeft <= 0 && <p className="text-xs text-red-700">The timer has ended. The server will enforce the deadline.</p>}
        </section>
      )}

      {phase === "score" && <section className="flex flex-1 items-center justify-center"><p className="text-center text-sm font-semibold">Checking your answers on the server…</p></section>}
    </main>
  );
}
