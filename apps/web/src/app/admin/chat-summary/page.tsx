"use client";

import { useEffect, useState } from "react";
import { createClient } from "../../../lib/supabase/client";

type Thread = { id: string; thread_type: "main_house" | "viewer" };

export default function AdminChatSummaryPage() {
  const [supabase] = useState(() => createClient());
  const [threads, setThreads] = useState<Thread[]>([]);
  const [threadId, setThreadId] = useState("");
  const [week, setWeek] = useState("1");
  const [summary, setSummary] = useState("");
  const [error, setError] = useState("");
  const [notice, setNotice] = useState("");
  const [loading, setLoading] = useState(true);
  useEffect(() => {
    let alive = true;
    void (async () => {
      const { data: auth } = await supabase.auth.getUser();
      if (!auth.user || auth.user.app_metadata?.role !== "admin") {
        if (alive) { setError("Admin access is required."); setLoading(false); }
        return;
      }
      const { data: season, error: seasonError } = await supabase.from("seasons").select("id")
        .in("phase", ["live", "finale"]).order("created_at", { ascending: false }).limit(1).maybeSingle();
      if (seasonError || !season) {
        if (alive) { setError(seasonError?.message || "No live season is available."); setLoading(false); }
        return;
      }
      const { data, error: threadError } = await supabase.from("chat_threads")
        .select("id,thread_type").eq("season_id", season.id).in("thread_type", ["main_house", "viewer"]);
      if (alive) {
        if (threadError) setError(threadError.message);
        else { setThreads((data || []) as Thread[]); setThreadId(data?.[0]?.id || ""); }
        setLoading(false);
      }
    })();
    return () => { alive = false; };
  }, [supabase]);

  async function publish() {
    setError(""); setNotice("");
    if (!threadId || !summary.trim() || summary.trim().length < 20) {
      setError("Choose a thread and enter a summary of at least 20 characters."); return;
    }
    const { data: auth } = await supabase.auth.getUser();
    if (!auth.user) { setError("Sign in again to publish."); return; }
    const { error: insertError } = await supabase.from("chat_weekly_summaries").upsert({
      thread_id: threadId, week_number: Number(week), summary: summary.trim(), created_by: auth.user.id,
    }, { onConflict: "thread_id,week_number" });
    if (insertError) setError(insertError.message);
    else { setNotice("Weekly thread summary published."); setSummary(""); }
  }

  return <main className="mx-auto min-h-screen max-w-3xl space-y-5 p-5">
    <a href="/" className="text-sm text-blue-600">← Gist House</a>
    <header><p className="text-xs font-semibold uppercase tracking-widest text-amber-600">Admin workspace</p><h1 className="text-3xl font-bold">Weekly chat summaries</h1><p className="mt-2 text-sm text-neutral-600">Publish a separate weekly recap for the selected shared thread. These summaries do not alter Stage 4 housemate memories.</p></header>
    {loading ? <p>Loading chat threads…</p> : <section className="space-y-4 rounded-2xl border p-5">
      <label className="block text-sm font-medium">Conversation<select value={threadId} onChange={(e) => setThreadId(e.target.value)} className="mt-1 w-full rounded-lg border p-3">{threads.map((t) => <option key={t.id} value={t.id}>{t.thread_type === "main_house" ? "Main-house thread" : "Viewer thread"}</option>)}</select></label>
      <label className="block text-sm font-medium">Week number<input type="number" min="1" max="20" value={week} onChange={(e) => setWeek(e.target.value)} className="mt-1 w-full rounded-lg border p-3"/></label>
      <label className="block text-sm font-medium">Weekly summary<textarea value={summary} onChange={(e) => setSummary(e.target.value)} minLength={20} maxLength={3000} rows={7} placeholder="Summarise the important conversation themes and moments…" className="mt-1 w-full rounded-lg border p-3"/></label>
      <button onClick={() => void publish()} disabled={!threadId || summary.trim().length < 20} className="rounded-xl bg-slate-950 px-5 py-3 font-semibold text-white disabled:opacity-50">Publish summary</button>
    </section>}
    {notice && <p role="status" className="text-sm text-emerald-700">{notice}</p>}
    {error && <p role="alert" className="text-sm text-red-700">{error}</p>}
  </main>;
}
