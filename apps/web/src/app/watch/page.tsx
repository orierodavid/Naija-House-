"use client";

import Link from "next/link";
import { useCallback, useEffect, useState } from "react";
import { createClient } from "../../lib/supabase/client";

type Feed = {
  season: { name: string; phase: string; current_week: number; season_weeks: number } | null;
  housemates: { name: string; title: string | null; status: string }[];
  events: { type: string; week: number | null; label: string | null; payload: Record<string, unknown>; created_at: string }[];
  updated_at: string;
};

const pretty = (value: string) => value.replaceAll("_", " ").replace(/\b\w/g, (c) => c.toUpperCase());

export default function WatchPage() {
  const [feed, setFeed] = useState<Feed | null>(null);
  const [error, setError] = useState("");
  const [loading, setLoading] = useState(true);
  const load = useCallback(async () => {
    const supabase = createClient();
    const { data, error: requestError } = await supabase.rpc("get_public_house_feed");
    if (requestError) setError("The public house feed is temporarily unavailable.");
    else { setFeed(data as Feed); setError(""); }
    setLoading(false);
  }, []);

  useEffect(() => {
    void load();
    const timer = window.setInterval(() => void load(), 30000);
    return () => window.clearInterval(timer);
  }, [load]);

  return (
    <main className="min-h-screen bg-[#06143b] text-white">
      <header className="mx-auto flex max-w-7xl items-center justify-between px-5 py-5">
        <Link href="/" className="text-2xl font-black">Gist <span className="text-amber-400">House</span></Link>
        <nav className="flex items-center gap-2">
          <Link href="/login" className="rounded-lg border border-white/30 px-4 py-2 text-sm font-semibold">Sign in</Link>
          <Link href="/signup" className="rounded-lg bg-amber-400 px-4 py-2 text-sm font-extrabold text-[#101a3c]">Sign up</Link>
        </nav>
      </header>

      <div className="mx-auto grid max-w-7xl gap-6 px-5 pb-12 lg:grid-cols-[1fr_340px]">
        <section className="space-y-5">
          <div>
            <p className="text-xs font-bold uppercase tracking-[.2em] text-amber-300">Guest viewing · Read only</p>
            <h1 className="mt-2 text-4xl font-black sm:text-5xl">Inside the House</h1>
            <p className="mt-3 max-w-2xl text-blue-100/75">Follow public house updates without an account. Create an account or sign in when you want to vote, chat, rate meals or take part.</p>
          </div>

          <div className="overflow-hidden rounded-3xl border border-amber-300/30 bg-gradient-to-br from-[#173d83] via-[#10275b] to-[#081536] shadow-2xl">
            <div className="flex items-center justify-between border-b border-white/10 px-5 py-4">
              <span className="font-extrabold tracking-wide text-amber-300">GIST HOUSE · LIVE FEED</span>
              <span className="rounded-full bg-red-600 px-3 py-1 text-[10px] font-black tracking-widest">● PUBLIC UPDATES</span>
            </div>
            <div className="grid min-h-64 place-items-center bg-[radial-gradient(ellipse_at_50%_80%,rgba(245,158,11,.22),transparent_55%)] p-8 text-center">
              <div>
                <div className="text-6xl">⌂</div>
                <p className="mt-4 text-2xl font-black">{feed?.season?.name || "The Gist House"}</p>
                <p className="mt-2 text-sm text-blue-100/70">{feed?.season ? `Week ${feed.season.current_week} of ${feed.season.season_weeks} · ${pretty(feed.season.phase)}` : "Follow the latest public updates from the house."}</p>
              </div>
            </div>
            <div className="border-t border-white/10 p-5">
              <h2 className="font-bold">Latest house updates</h2>
              {loading && <p className="mt-3 text-sm text-blue-100/60">Loading public updates…</p>}
              {error && <p role="alert" className="mt-3 text-sm text-amber-200">{error}</p>}
              {!loading && !error && feed?.events?.length === 0 && <p className="mt-3 text-sm text-blue-100/60">No public updates have been posted yet. Check back soon.</p>}
              <div className="mt-3 space-y-3">
                {feed?.events?.map((event, index) => (
                  <article key={event.created_at + index} className="rounded-xl border border-white/10 bg-black/15 p-3">
                    <div className="flex items-center justify-between gap-3">
                      <p className="font-semibold">{pretty(event.type)}</p>
                      <time className="shrink-0 text-xs text-blue-100/50">{new Date(event.created_at).toLocaleString()}</time>
                    </div>
                    {event.label && <p className="mt-1 text-sm text-blue-100/70">{event.label}</p>}
                    {typeof event.payload?.dish_name === "string" && <p className="mt-1 text-sm">{event.payload.dish_name}</p>}
                    {typeof event.payload?.message === "string" && <p className="mt-1 text-sm">{event.payload.message}</p>}
                    {event.week && <p className="mt-1 text-xs text-blue-100/50">Week {event.week}</p>}
                  </article>
                ))}
              </div>
            </div>
          </div>
          <p className="text-xs text-blue-100/50">This guest page only displays updates marked for viewers or everyone. It does not expose private conversations, housemate-only events or account information.</p>
        </section>

        <aside className="space-y-4">
          <section className="rounded-2xl border border-white/15 bg-[#10265e] p-5">
            <h2 className="text-lg font-extrabold">Housemates</h2>
            <p className="mt-1 text-xs text-blue-100/60">Public roster · no private account details</p>
            {feed?.housemates?.length ? <ul className="mt-4 space-y-2">{feed.housemates.map((person, index) => <li key={person.name + index} className="flex items-center justify-between gap-2 rounded-lg bg-white/5 px-3 py-2"><span className="font-medium">{person.name}{person.title ? <span className="block text-xs text-blue-100/50">{person.title}</span> : null}</span><span className="text-xs capitalize text-blue-100/60">{pretty(person.status)}</span></li>)}</ul> : <p className="mt-4 text-sm text-blue-100/60">The public roster will appear when a season goes live.</p>}
          </section>
          <section className="rounded-2xl border border-amber-300/30 bg-[#172d62] p-5">
            <h2 className="text-lg font-extrabold">Want to participate?</h2>
            <p className="mt-2 text-sm leading-6 text-blue-100/70">An account is required to vote, chat, rate meals and use interactive features. Watching public updates stays free.</p>
            <Link href="/signup" className="mt-4 block rounded-xl bg-gradient-to-b from-amber-300 to-orange-500 p-3 text-center font-extrabold text-[#1b1740]">Create free account</Link>
            <Link href="/login" className="mt-3 block text-center text-sm font-semibold text-amber-200 underline">Already have an account? Sign in</Link>
          </section>
        </aside>
      </div>
    </main>
  );
}
