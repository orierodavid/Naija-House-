"use client";

import { useCallback, useEffect, useState } from "react";
import { createClient } from "../../../lib/supabase/client";

type PrivateThread = {
  id: string; title: string | null; season_id: string;
  participant_count: number; acknowledged_count: number; shared: boolean;
};

export default function PrivateChatDisclosureAdminPage() {
  const [supabase] = useState(() => createClient());
  const [threads, setThreads] = useState<PrivateThread[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState("");
  const [notice, setNotice] = useState("");
  const [busy, setBusy] = useState<string | null>(null);

  const refresh = useCallback(async () => {
    const { data: auth } = await supabase.auth.getUser();
    if (!auth.user || auth.user.app_metadata?.role !== "admin") {
      setError("Admin access is required."); setLoading(false); return;
    }
    const { data, error: rpcError } = await supabase.rpc("stage07_admin_list_private_threads");
    if (rpcError) setError(rpcError.message);
    else setThreads((Array.isArray(data) ? data : []) as PrivateThread[]);
    setLoading(false);
  }, [supabase]);

  useEffect(() => { void refresh(); }, [refresh]);

  async function act(threadId: string, action: "request" | "share") {
    setBusy(threadId); setError(""); setNotice("");
    const fn = action === "request" ? "stage07_request_private_chat_disclosure" : "stage07_share_private_chat_with_viewers";
    const { data, error: rpcError } = await supabase.rpc(fn, { p_thread_id: threadId });
    if (rpcError) setError(rpcError.message);
    else setNotice(action === "request"
      ? `Disclosure notices sent to ${data} participants.`
      : `Shared ${data} acknowledged messages with viewers.`);
    await refresh();
    setBusy(null);
  }

  return <main className="mx-auto min-h-screen max-w-4xl space-y-5 p-5">
    <a href="/" className="text-sm text-blue-600">← Gist House</a>
    <header><p className="text-xs font-semibold uppercase tracking-widest text-amber-600">Admin workspace</p><h1 className="text-3xl font-bold">Private chat disclosure</h1><p className="mt-2 text-sm text-neutral-600">Private conversations are never visible to admins or viewers by default. Send a clear notice first. A transcript can be shared only after every participant acknowledges.</p></header>
    {loading ? <p>Loading private-thread metadata…</p> : threads.length === 0 ? <p className="rounded-xl border p-4 text-sm">There are no private conversations.</p> : <div className="space-y-3">{threads.map((thread) => <article key={thread.id} className="space-y-3 rounded-2xl border p-4">
      <div className="flex flex-wrap items-center justify-between gap-2"><div><h2 className="font-semibold">{thread.title || "Private conversation"}</h2><p className="text-xs text-neutral-500">{thread.participant_count} participants · {thread.acknowledged_count} acknowledgements</p></div>{thread.shared && <span className="rounded-full bg-emerald-100 px-3 py-1 text-xs text-emerald-800">Shared with viewers</span>}</div>
      <div className="flex flex-wrap gap-2">
        <button disabled={busy === thread.id || thread.shared} onClick={() => void act(thread.id,"request")} className="rounded-lg border px-3 py-2 text-sm disabled:opacity-50">{busy === thread.id ? "Working…" : "Send disclosure notices"}</button>
        <button disabled={busy === thread.id || thread.shared || thread.acknowledged_count !== thread.participant_count} onClick={() => void act(thread.id,"share")} className="rounded-lg bg-slate-950 px-3 py-2 text-sm text-white disabled:opacity-40">Share acknowledged transcript</button>
      </div>
      {!thread.shared && thread.acknowledged_count !== thread.participant_count && <p className="text-xs text-amber-700">Waiting for every participant to acknowledge. No transcript is visible to viewers yet.</p>}
    </article>)}</div>}
    {notice && <p role="status" className="text-sm text-emerald-700">{notice}</p>}
    {error && <p role="alert" className="text-sm text-red-700">{error}</p>}
  </main>;
}
