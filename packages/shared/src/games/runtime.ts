import type { GamePhase } from "./catalog";

export type GameAnswerMap = Record<string, unknown>;
export interface GameRuntimeState {
  phase: GamePhase;
  answers: GameAnswerMap;
  startedAt: string | null;
}
export interface GamePrompt {
  id: string;
  prompt: string;
  choices?: readonly unknown[];
  items?: readonly unknown[];
}
export interface GameViewModel {
  title: string;
  instructions: string;
  promptBlocks: readonly GamePrompt[];
  rawChallenge: Readonly<Record<string, unknown>>;
}

/** Convert any of the 13 data-driven engine payloads into one small renderer-friendly view model. */
export function toGameViewModel(title: string, instructions: string, challenge: Readonly<Record<string, unknown>>): GameViewModel {
  const source = (challenge.questions ?? challenge.rounds ?? challenge.steps ?? challenge.items ?? challenge.pattern ?? challenge.signals ?? challenge.stops) as unknown;
  const promptBlocks: GamePrompt[] = Array.isArray(source)
    ? source.map((item, index) => {
        if (item && typeof item === "object" && !Array.isArray(item)) {
          const row = item as Record<string, unknown>;
          return { id: String(row.id ?? `item-${index+1}`), prompt: String(row.prompt ?? row.label ?? row.name ?? `Item ${index+1}`), choices: Array.isArray(row.choices) ? row.choices : undefined, items: Array.isArray(row.items) ? row.items : undefined };
        }
        return { id: `item-${index+1}`, prompt: String(item) };
      })
    : [];
  return { title, instructions, promptBlocks, rawChallenge: challenge };
}
export function createGameRuntime(): GameRuntimeState {
  return { phase: "setup", answers: {}, startedAt: null };
}
export function startGameRuntime(state: GameRuntimeState, serverStartedAt: string): GameRuntimeState {
  if (state.phase !== "setup") throw new Error("Game can only start from setup.");
  return { ...state, phase: "play", startedAt: serverStartedAt };
}
export function recordGameAnswer(state: GameRuntimeState, key: string, value: unknown): GameRuntimeState {
  if (state.phase !== "play") throw new Error("Answers can only be recorded while playing.");
  if (!key.trim()) throw new Error("Answer key is required.");
  return { ...state, answers: { ...state.answers, [key]: value } };
}
/** The client sends answers only. Score and timing are always calculated by the Edge Function. */
export function prepareGameSubmission(state: GameRuntimeState): GameAnswerMap {
  if (state.phase !== "play") throw new Error("Only an active game can be submitted.");
  return { ...state.answers };
}
export function markGameSubmitted(state: GameRuntimeState): GameRuntimeState {
  if (state.phase !== "play") throw new Error("Only an active game can be submitted.");
  return { ...state, phase: "score" };
}
export function showGameResult(state: GameRuntimeState): GameRuntimeState {
  if (state.phase !== "score") throw new Error("Result is not ready.");
  return { ...state, phase: "result" };
}
