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
const rooms = [
  { name: "Living Room", detail: "House announcements and public moments", icon: "▰" },
  { name: "Kitchen", detail: "Meals, cooking and weekly food updates", icon: "♨" },
  { name: "Garden", detail: "Outdoor house moments", icon: "♧" },
  { name: "Bedroom", detail: "Publicly shared house updates", icon: "▤" },
  { name: "Arena", detail: "Games and weekly challenges", icon: "◇" },
  { name: "Eviction Stage", detail: "Official eviction and finale updates", icon: "✦" },
];

export default function WatchPage() {
  const [feed, setFeed] = useState<Feed | null>(null);
  const [error, setError] = useState("");
  const [loading, setLoading] = useState(true);
  const [signedIn, setSignedIn] = useState(false);
  const load = useCallback(async () => {
    const supabase = createClient();
    const [{ data, error: requestError }, { data: auth }] = await Promise.all([
      supabase.rpc("get_public_house_feed"),
      supabase.auth.getUser(),
    ]);
    if (requestError) setError("The public house feed is temporarily unavailable.");
    else { setFeed(data as Feed); setError(""); }
    setSignedIn(Boolean(auth.user));
    setLoading(false);
  }, []);

  useEffect(() => {
    void load();
    const timer = window.setInterval(() => void load(), 30000);
    return () => window.clearInterval(timer);
  }, [load]);

  const participateHref = signedIn ? "/meals" : "/signup";
  const participateLabel = signedIn ? "Open viewer activities" : "Create account to participate";

  return (
    <main className="min-h-screen bg-[#07132f] text-white">
      <header className="border-b border-white/10 bg-[#091a3c]">
        <div className="mx-auto flex max-w-[1440px] items-center justify-between gap-4 px-4 py-4 sm:px-7">
          <Link href="/" className="shrink-0 text-2xl font-black tracking-tight">GIST <span className="text-amber-400">HOUSE</span></Link>
          <nav aria-label="Main navigation" className="hidden items-center gap-6 text-sm font-semibold text-blue-100/80 md:flex">
            <a href="#live" className="text-amber-300">Live</a><a href="#rooms">Rooms</a><a href="#housemates">Housemates</a><a href="#highlights">Highlights</a><a href="#updates">News</a>
          </nav>
          <div className="flex items-center gap-2">
            <span className="hidden text-xs text-blue-100/60 sm:inline">{signedIn ? "Viewer account" : "Guest mode · read only"}</span>
            <Link href={signedIn ? "/login" : "/login"} className="rounded-lg border border-white/25 px-3 py-2 text-sm font-semibold">Sign in</Link>
            <Link href={participateHref} className="rounded-lg bg-amber-400 px-3 py-2 text-sm font-extrabold text-[#111b38]">{signedIn ? "Participate" : "Sign up"}</Link>
          </div>
        </div>
      </header>

      <div className="mx-auto max-w-[1440px] px-4 pb-12 pt-6 sm:px-7">
        <div className="mb-5 flex flex-wrap items-end justify-between gap-3">
          <div><p className="text-xs font-bold uppercase tracking-[.22em] text-amber-300">The house · Live experience</p><h1 className="mt-1 text-3xl font-black sm:text-4xl">Inside Gist House</h1><p className="mt-2 text-sm text-blue-100/65">Watch public updates for free. An account is required to vote, chat or participate.</p></div>
          <div className="rounded-xl border border-white/10 bg-white/5 px-4 py-2 text-right"><p className="text-[10px] font-bold uppercase tracking-widest text-blue-100/50">Season status</p><p className="mt-1 font-bold text-amber-200">{feed?.season ? `Week ${feed.season.current_week} / ${feed.season.season_weeks}` : "Awaiting live season"}</p></div>
        </div>

        <div className="grid gap-5 xl:grid-cols-[minmax(0,1fr)_360px]">
          <section id="live" className="min-w-0 space-y-5">
            <div className="overflow-hidden rounded-2xl border border-amber-300/25 bg-[#0e2148] shadow-2xl">
              <div className="flex flex-wrap items-center justify-between gap-3 border-b border-white/10 px-4 py-3 sm:px-5">
                <div><p className="text-xs font-black tracking-[.18em] text-amber-300">GIST HOUSE BROADCAST</p><p className="mt-1 text-sm text-blue-100/65">{feed?.season?.name || "The Gist House"}</p></div>
                <span className="rounded-full border border-red-400/40 bg-red-500/15 px-3 py-1 text-[10px] font-black tracking-widest text-red-200">● PUBLIC FEED</span>
              </div>
              <div className="relative grid min-h-[300px] place-items-center overflow-hidden bg-[radial-gradient(ellipse_at_50%_100%,rgba(234,158,62,.30),transparent_45%),linear-gradient(135deg,#163a62,#0b1b3d_65%,#07132f)] p-8 text-center sm:min-h-[390px]">
                <div className="absolute inset-0 opacity-20" style={{backgroundImage:"linear-gradient(rgba(255,255,255,.08) 1px,transparent 1px),linear-gradient(90deg,rgba(255,255,255,.08) 1px,transparent 1px)",backgroundSize:"42px 42px"}} />
                <div className="relative max-w-lg">
                  <div className="mx-auto grid h-20 w-20 place-items-center rounded-2xl border border-amber-200/40 bg-amber-300/10 text-5xl text-amber-200">⌂</div>
                  <h2 className="mt-5 text-2xl font-black sm:text-3xl">{feed?.season?.name || "Welcome to Gist House"}</h2>
                  <p className="mt-2 text-sm leading-6 text-blue-100/70">{feed?.season ? `Week ${feed.season.current_week} of ${feed.season.season_weeks} · ${pretty(feed.season.phase)}` : "Public house coverage will appear here when a season is live."}</p>
                  <p className="mt-4 inline-flex rounded-full border border-white/15 bg-black/20 px-3 py-2 text-xs text-blue-100/70">Guest access · Public information only</p>
                </div>
              </div>
              <div className="flex flex-wrap items-center justify-between gap-3 border-t border-white/10 bg-[#0a1937] px-4 py-3">
                <p className="text-xs text-blue-100/55">Public house updates refresh automatically.</p>
                <Link href={participateHref} className="rounded-lg bg-amber-400 px-4 py-2 text-xs font-extrabold text-[#111b38]">{participateLabel}</Link>
              </div>
            </div>

            <section id="rooms" className="space-y-3">
              <div className="flex items-center justify-between"><h2 className="text-lg font-extrabold">Explore the house</h2><span className="text-xs text-blue-100/50">Public room guide</span></div>
              <div className="grid grid-cols-2 gap-3 md:grid-cols-3">
                {rooms.map((room, index) => <a key={room.name} href="#updates" className="group rounded-xl border border-white/10 bg-[#10244a] p-4 transition hover:border-amber-300/50 hover:bg-[#152d58]"><div className="mb-5 flex h-20 items-center justify-between rounded-lg bg-gradient-to-br from-[#31577b] to-[#132342] px-4"><span className="text-3xl text-amber-200">{room.icon}</span><span className="text-[10px] font-bold tracking-widest text-white/45">0{index+1}</span></div><h3 className="font-bold group-hover:text-amber-200">{room.name}</h3><p className="mt-1 text-xs leading-5 text-blue-100/55">{room.detail}</p></a>)}
              </div>
            </section>

            <section id="updates" className="rounded-2xl border border-white/10 bg-[#0d2043] p-4 sm:p-5">
              <div className="flex items-center justify-between gap-3"><h2 className="text-lg font-extrabold">Latest public updates</h2><button type="button" onClick={()=>{setLoading(true);void load()}} className="rounded-lg border border-white/15 px-3 py-2 text-xs font-semibold">Refresh</button></div>
              {loading && <p className="mt-4 text-sm text-blue-100/60">Loading public updates…</p>}
              {error && <p role="alert" className="mt-4 text-sm text-amber-200">{error}</p>}
              {!loading && !error && !feed?.events?.length && <p className="mt-4 rounded-xl border border-dashed border-white/15 p-5 text-sm text-blue-100/55">No public updates have been published yet. Check back when the house goes live.</p>}
              <div className="mt-4 space-y-3">{feed?.events?.map((event,index)=><article key={event.created_at+index} className="rounded-xl border border-white/10 bg-black/15 p-4"><div className="flex flex-wrap items-center justify-between gap-2"><p className="font-bold">{pretty(event.type)}</p><time className="text-xs text-blue-100/45">{new Date(event.created_at).toLocaleString()}</time></div>{event.label&&<p className="mt-1 text-sm text-blue-100/70">{event.label}</p>}{typeof event.payload?.dish_name==="string"&&<p className="mt-2 text-sm">{event.payload.dish_name}</p>}{typeof event.payload?.message==="string"&&<p className="mt-2 text-sm">{event.payload.message}</p>}{event.week&&<p className="mt-2 text-[11px] text-blue-100/45">Week {event.week}</p>}</article>)}</div>
            </section>
          </section>

          <aside className="space-y-5">
            <section id="housemates" className="rounded-2xl border border-white/10 bg-[#0d2043] p-5">
              <div className="flex items-center justify-between"><h2 className="font-extrabold">Housemates</h2><span className="text-xs text-blue-100/45">{feed?.housemates?.length || 0} listed</span></div>
              <p className="mt-1 text-xs text-blue-100/50">Public roster · no private account details</p>
              {feed?.housemates?.length ? <ul className="mt-4 space-y-2">{feed.housemates.map((person,index)=><li key={person.name+index} className="flex items-center justify-between gap-2 rounded-lg bg-white/5 px-3 py-3"><span className="text-sm font-semibold">{person.name}{person.title?<span className="block text-xs font-normal text-blue-100/45">{person.title}</span>:null}</span><span className="text-[10px] capitalize text-blue-100/50">{pretty(person.status)}</span></li>)}</ul> : <p className="mt-4 text-sm text-blue-100/55">The public roster appears when a season is live.</p>}
            </section>

            <section id="highlights" className="rounded-2xl border border-white/10 bg-[#0d2043] p-5">
              <h2 className="font-extrabold">Chat · Vote · Info</h2>
              <p className="mt-2 text-sm leading-6 text-blue-100/60">You can see public updates as a guest. Participation features are reserved for registered viewers.</p>
              <div className="mt-4 grid grid-cols-3 gap-2">{["Chat","Vote","Info"].map(item=><div key={item} className="rounded-lg border border-white/10 bg-white/5 py-3 text-center text-xs font-bold">{item}<span className="mt-1 block text-[9px] text-amber-200/70">{signedIn?"Account":"Sign up"}</span></div>)}</div>
              <Link href={participateHref} className="mt-4 block rounded-xl bg-gradient-to-b from-amber-300 to-orange-500 p-3 text-center text-sm font-extrabold text-[#1b173d]">{participateLabel}</Link>
              {!signedIn&&<Link href="/login" className="mt-3 block text-center text-xs font-semibold text-amber-200 underline">Already registered? Sign in</Link>}
            </section>
            <div className="rounded-xl border border-dashed border-white/15 bg-white/[.03] p-5 text-center"><p className="text-[10px] font-bold uppercase tracking-[.2em] text-blue-100/35">Partner space</p><p className="mt-2 text-xs text-blue-100/45">Sponsor placements will appear here.</p></div>
          </aside>
        </div>
        <footer className="mt-8 border-t border-white/10 pt-5 text-center text-xs text-blue-100/40">Guest viewing is read-only. Private housemate activity and account information are not shown.</footer>
      </div>
    </main>
  );
}
