"use client";

import { useCallback, useEffect, useState } from "react";
import { createClient } from "../../lib/supabase/client";
import { ChatPanel } from "./ChatPanel";

type RosterMember = { user_id: string; characters: { name: string } | null };
type PrivateThread = { id: string; title: string | null; created_at: string };

export function HouseChatWorkspace() {
  const [supabase] = useState(() => createClient());
  const [userId, setUserId] = useState<string | null>(null);
  const [seasonId, setSeasonId] = useState<string | null>(null);
  const [roster, setRoster] = useState<RosterMember[]>([]);
  const [threads, setThreads] = useState<PrivateThread[]>([]);
  const [selected, setSelected] = useState<string | null>(null);
  const [participants, setParticipants] = useState<string[]>([]);
  const [title, setTitle] = useState("");
  const [creating, setCreating] = useState(false);
  const [notice, setNotice] = useState("");
  const [error, setError] = useState("");

  const refresh = useCallback(async () => {
    setError("");
    const { data: auth, error: authError } = await supabase.auth.getUser();
    if (authError || !auth.user) { setError("Sign in with a housemate account to use house chat."); return; }
    if (auth.user.app_metadata?.role !== "housemate") { setError("House chat is available to signed-in housemates only."); return; }
    setUserId(auth.user.id);
    const { data: season, error: seasonError } = await supabase.from("seasons").select("id")
      .in("phase", ["live", "finale"]).order("created_at", { ascending: false }).limit(1).maybeSingle();
    if (seasonError || !season) { setError(seasonError?.message || "There is no live season."); return; }
    setSeasonId(season.id);
    const [{ data: members, error: membersError }, { data: privateThreads, error: threadsError }] = await Promise.all([
      supabase.from("housemates").select("user_id,characters(name)").eq("season_id", season.id).eq("status", "active"),
      supabase.from("chat_threads").select("id,title,created_at").eq("season_id", season.id).eq("thread_type", "private").order("created_at", { ascending: false }),
    ]);
    if (membersError) setError(membersError.message);
    else setRoster((members || []) as unknown as RosterMember[]);
    if (threadsError) setError(threadsError.message);
    else {
      const list = (privateThreads || []) as PrivateThread[];
      setThreads(list);
      if (selected && !list.some((item) => item.id === selected)) setSelected(null);
    }
  }, [selected, supabase]);

  useEffect(() => { void refresh(); }, [refresh]);

  async function createPrivateThread() {
    if (!seasonId || !userId || participants.length < 1 || participants.length > 2 || creating) return;
    setCreating(true); setError(""); setNotice("");
    const ids = [userId, ...participants.filter((id) => id !== userId)];
    const { data, error: rpcError } = await supabase.rpc("stage07_create_private_chat_thread", {
      p_season_id: seasonId, p_participant_user_ids: ids, p_title: title.trim() || null,
    });
    if (rpcError) setError(rpcError.message);
    else {
      setSelected(String(data)); setParticipants([]); setTitle("");
      setNotice("Private conversation created. Only its participants can read it.");
      await refresh();
    }
    setCreating(false);
  }

  return <main className="house-shell min-h-screen px-4 py-6 md:px-8">
    <header className="house-nav"><a className="brand-mark" href="/">♛ <span>Gist <b>House</b></span></a><nav className="desktop-nav"><a href="/">House overview</a><a href="/live">Viewer live house</a><a href="/chores">Housemate tools</a></nav></header>
    <section className="mx-auto grid max-w-6xl gap-5 py-6 lg:grid-cols-[300px_1fr]">
      <aside className="space-y-4 rounded-2xl border border-blue-300/20 bg-slate-950/70 p-4 text-white">
        <div><p className="text-xs uppercase tracking-widest text-amber-300">Housemate space</p><h1 className="text-2xl font-bold">House chat</h1><p className="mt-1 text-sm text-slate-300">Talk with the house or start a private conversation with up to two other housemates.</p></div>
        <div className="rounded-xl border border-blue-300/20 p-3"><h2 className="font-semibold">Main house</h2><p className="my-2 text-xs text-slate-300">Shared with active housemates only.</p><a className="inline-block rounded-lg bg-amber-500 px-3 py-2 text-sm font-semibold text-slate-950" href="/house-chat?thread=main">Open main-house chat</a></div>
        <div className="space-y-2"><h2 className="font-semibold">Your private chats</h2>{threads.length === 0 ? <p className="text-xs text-slate-400">No private conversations yet.</p> : threads.map((thread) => <button key={thread.id} onClick={() => setSelected(thread.id)} className={`block w-full rounded-lg border p-3 text-left text-sm ${selected === thread.id ? "border-amber-400 bg-blue-900" : "border-blue-300/20 bg-slate-900"}`}>{thread.title || "Private conversation"}<small className="mt-1 block text-slate-400">{new Date(thread.created_at).toLocaleDateString()}</small></button>)}</div>
        <div className="space-y-2 border-t border-blue-300/20 pt-3"><h2 className="font-semibold">Start a private chat</h2><p className="text-xs text-slate-300">You are automatically included. Choose one or two active housemates. Other housemates and viewers cannot read this chat.</p>
          <label className="block text-xs text-slate-300">Conversation name (optional)<input value={title} onChange={(e) => setTitle(e.target.value)} maxLength={80} className="mt-1 w-full rounded-lg bg-slate-900 p-2 text-sm text-white" placeholder="e.g. Kitchen team"/></label>
          <label className="block text-xs text-slate-300">Participants<select multiple value={participants} onChange={(e) => setParticipants(Array.from(e.target.selectedOptions).map((o) => o.value).slice(0,2))} className="mt-1 h-32 w-full rounded-lg bg-slate-900 p-2 text-sm text-white">{roster.filter((m) => m.user_id !== userId).map((m) => <option key={m.user_id} value={m.user_id}>{m.characters?.name || "Housemate"}</option>)}</select></label>
          <p className="text-xs text-slate-400">{participants.length + (userId ? 1 : 0)} of 3 participants selected</p>
          <button onClick={() => void createPrivateThread()} disabled={creating || !userId || participants.length < 1 || participants.length > 2} className="w-full rounded-lg bg-amber-500 p-2 font-semibold text-slate-950 disabled:opacity-50">{creating ? "Creating…" : "Create private chat"}</button>
        </div>
        {notice && <p role="status" className="text-xs text-emerald-300">{notice}</p>}
        {error && <p role="alert" className="text-xs text-red-300">{error}</p>}
      </aside>
      <section className="min-w-0 rounded-2xl border border-blue-300/20 bg-slate-950/70 p-3 text-white">
        {selected ? <ChatPanel audience="housemate" privateThreadId={selected}/> : <ChatPanel audience="housemate"/>}
      </section>
    </section>
  </main>;
}
