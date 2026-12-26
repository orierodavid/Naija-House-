"use client";

import { useEffect, useMemo, useState } from "react";
import { createClient } from "../../lib/supabase/client";
import { GamePlayer } from "../../games/GamePlayer";
import type { GameStartPayload, GameSubmissionResult, TimedActionResult } from "../../games/types";

type Session = { id: string; game_id: string; session_type: string; opens_at: string; closes_at: string };
type Game = { slug: string; title: string; engine_key: any; public_config: Record<string, unknown> };

export function HousemateGameWorkspace() {
  const supabase = useMemo(() => createClient(), []);
  const [session, setSession] = useState<Session | null>(null);
  const [game, setGame] = useState<Game | null>(null);
  const [loading, setLoading] = useState(true);
  const [notice, setNotice] = useState("Loading the scheduled house game…");

  useEffect(() => {
    let active = true;
    async function load() {
      setLoading(true);
      const { data: { user }, error: authError } = await supabase.auth.getUser();
      if (authError || !user || user.app_metadata?.role !== "housemate") {
        if (active) { setNotice("Sign in with a housemate account to play."); setLoading(false); }
        return;
      }
      const { data: season, error: seasonError } = await supabase.from("seasons")
        .select("id,current_week").in("phase", ["live", "finale"])
        .order("created_at", { ascending: false }).limit(1).maybeSingle();
      if (seasonError || !season) {
        if (active) { setNotice(seasonError?.message || "There is no live season."); setLoading(false); }
        return;
      }
      const now = new Date().toISOString();
      const { data: sessions, error: sessionError } = await supabase.from("game_sessions")
        .select("id,game_id,session_type,opens_at,closes_at")
        .eq("season_id", season.id).eq("week_number", season.current_week)
        .in("session_type", ["hoh", "wager"]).eq("status", "open")
        .lte("opens_at", now).gt("closes_at", now).order("opens_at", { ascending: true }).limit(1);
      if (sessionError || !sessions?.length) {
        if (active) { setNotice(sessionError?.message || "No house game is open right now. Check back at the scheduled game time."); setLoading(false); }
        return;
      }
      const selected = sessions[0] as Session;
      const { data: catalog, error: catalogError } = await supabase.from("game_catalog")
        .select("slug,title,engine_key,public_config").eq("id", selected.game_id).single();
      if (catalogError || !catalog) {
        if (active) { setNotice(catalogError?.message || "The scheduled game is unavailable."); setLoading(false); }
        return;
      }
      if (active) { setSession(selected); setGame(catalog as Game); setNotice(""); setLoading(false); }
    }
    void load();
    return () => { active = false; };
  }, [supabase]);

  async function start(): Promise<GameStartPayload> {
    if (!session || !game) throw new Error("No scheduled game is ready.");
    const { data, error } = await supabase.functions.invoke("start-game", { body: { session_id: session.id } });
    if (error) throw error;
    return {
      attemptId: data.attempt_id,
      challenge: data.challenge,
      serverStartedAt: data.server_started_at,
      serverDeadline: data.server_deadline,
      attemptStatus: data.attempt_status,
    };
  }

  async function submit(attemptId: string, answers: Record<string, unknown>): Promise<GameSubmissionResult> {
    const { data, error } = await supabase.functions.invoke("submit-game-attempt", { body: { attempt_id: attemptId, answers } });
    if (error) throw error;
    return data as GameSubmissionResult;
  }

  async function recordAction(attemptId: string, clientActionId: string): Promise<TimedActionResult> {
    const { data, error } = await supabase.functions.invoke("record-game-action", { body: { attempt_id: attemptId, client_action_id: clientActionId } });
    if (error) throw error;
    return data as TimedActionResult;
  }

  if (loading) return <main className="mx-auto max-w-xl p-5">{notice}</main>;
  if (!session || !game) return <main className="mx-auto max-w-xl space-y-3 p-5"><h1 className="text-2xl font-bold">House games</h1><p role="status" className="rounded-xl border p-4">{notice}</p></main>;

  const config = game.public_config || {};
  return <main className="mx-auto max-w-xl space-y-4 p-4 pb-12">
    <header><p className="text-xs font-semibold uppercase tracking-wide text-neutral-500">Gist House · {session.session_type === "hoh" ? "Head of House" : "Wager"} game</p><h1 className="text-2xl font-bold">Today’s house game</h1></header>
    <GamePlayer
      game={{
        slug: game.slug,
        title: game.title,
        engineKey: game.engine_key,
        instructions: String(config.instructions || config.description || "Complete the challenge before the server deadline."),
        durationSeconds: Number(config.duration_seconds || 240),
      }}
      onStartAttempt={start}
      onSubmitAttempt={submit}
      onRecordAction={game.engine_key === "speed-tap" ? recordAction : undefined}
    />
  </main>;
}
