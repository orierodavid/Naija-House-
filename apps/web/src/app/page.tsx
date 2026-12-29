import Link from "next/link";

const rooms = [
  ["Viewer View", "Watch the live action, follow the house and vote.", "◉"],
  ["Housemate View", "Play games, handle chores and connect with the house.", "⌂"],
  ["Admin View", "Manage the season, house and live experience.", "♛"],
];

export default function Home() {
  return (
    <main className="min-h-screen overflow-hidden bg-[#06143b] text-white">
      <header className="relative z-10 mx-auto flex max-w-7xl items-center justify-between px-5 py-5 sm:px-8">
        <Link href="/" className="text-3xl font-black leading-none tracking-tight text-white">
          <span className="block text-sm text-amber-300">♛</span>
          Gist <span className="text-amber-400">House</span>
        </Link>
        <nav className="flex items-center gap-2 sm:gap-3">
          <Link href="/login" className="rounded-xl border border-white/30 px-4 py-2 text-sm font-semibold hover:bg-white/10">Sign in</Link>
          <Link href="/signup" className="rounded-xl bg-gradient-to-b from-amber-300 to-orange-500 px-4 py-2 text-sm font-extrabold text-[#1b1740] shadow-lg shadow-orange-500/20 hover:brightness-110">Sign up</Link>
        </nav>
      </header>

      <section className="relative mx-auto max-w-7xl px-5 pb-12 pt-5 sm:px-8 sm:pt-10">
        <div className="absolute inset-x-0 top-0 -z-0 h-[560px] bg-[radial-gradient(ellipse_at_50%_35%,rgba(30,92,220,.5),transparent_65%)]" />
        <div className="relative grid items-center gap-8 lg:grid-cols-[.9fr_1.1fr]">
          <div className="z-10 max-w-xl">
            <p className="mb-4 inline-flex rounded-full border border-amber-300/40 bg-amber-300/10 px-4 py-2 text-xs font-bold uppercase tracking-[.2em] text-amber-200">A premium 3D house experience</p>
            <h1 className="text-5xl font-black leading-[.98] tracking-tight sm:text-6xl lg:text-7xl">Welcome to <span className="text-amber-400">Gist House.</span></h1>
            <p className="mt-6 max-w-lg text-base leading-7 text-blue-100/80 sm:text-lg">Watch. Interact. Support. Step inside the house, follow every moment and be part of the conversation.</p>
            <div className="mt-8 flex flex-wrap gap-3">
              <Link href="/signup" className="rounded-xl bg-gradient-to-b from-amber-300 to-orange-500 px-7 py-4 font-extrabold text-[#1b1740] shadow-xl shadow-orange-500/25 transition hover:-translate-y-0.5">Join Gist House <span aria-hidden>→</span></Link>
              <Link href="/login" className="rounded-xl border border-white/35 bg-white/5 px-7 py-4 font-bold text-white transition hover:bg-white/10">Sign in</Link>
            </div>
            <p className="mt-4 text-xs text-blue-100/55">A house full of stories. Your voice is part of the show.</p>
          </div>

          <div className="relative mx-auto w-full max-w-2xl">
            <div className="absolute -inset-5 rounded-[2rem] bg-blue-500/20 blur-3xl" />
            <div className="relative overflow-hidden rounded-[1.6rem] border border-amber-200/50 bg-gradient-to-br from-[#173e92] via-[#10265e] to-[#080f32] p-3 shadow-2xl shadow-black/50">
              <div className="flex items-center justify-between px-3 py-2">
                <span className="text-sm font-black tracking-wide text-amber-300">♛ GIST HOUSE</span>
                <span className="rounded-full bg-red-600 px-3 py-1 text-[10px] font-black tracking-widest">● LIVE EXPERIENCE</span>
              </div>
              <div className="relative aspect-[1.42] overflow-hidden rounded-xl border border-white/20 bg-[radial-gradient(ellipse_at_50%_80%,#33884d_0%,#174d3c_35%,#142e69_65%,#091538_100%)]">
                <div className="absolute inset-x-[8%] bottom-[9%] h-[53%] skew-y-[-7deg] rounded-xl border-4 border-amber-200/70 bg-gradient-to-br from-[#d5a77b] via-[#8c5e52] to-[#263d7c] shadow-[0_22px_40px_rgba(0,0,0,.5)]" />
                <div className="absolute inset-x-[14%] bottom-[15%] h-[40%] skew-y-[-7deg] border-4 border-blue-200/50 bg-gradient-to-br from-[#1c4c9b] via-[#172f71] to-[#101c4d] shadow-inner" />
                <div className="absolute left-[27%] top-[21%] h-[31%] w-[46%] -skew-y-6 rounded-lg border-4 border-amber-200/70 bg-gradient-to-br from-[#203f92] to-[#07143d] shadow-xl">
                  <div className="flex h-full items-center justify-center text-center text-2xl font-black leading-none text-amber-300 drop-shadow-lg sm:text-4xl">GIST<br/>HOUSE</div>
                </div>
                <div className="absolute bottom-[20%] left-[8%] h-[18%] w-[20%] -skew-y-6 rounded-lg border-2 border-amber-100/70 bg-gradient-to-b from-[#ffcf8d] to-[#8b4d3f]" />
                <div className="absolute bottom-[22%] right-[8%] h-[21%] w-[22%] -skew-y-6 rounded-lg border-2 border-amber-100/70 bg-gradient-to-b from-[#f5c18c] to-[#82443e]" />
                <div className="absolute bottom-[5%] left-[35%] h-[18%] w-[30%] rounded-[50%] border-[5px] border-amber-400 bg-[#142c79] shadow-[0_0_24px_rgba(245,158,11,.45)]" />
                <div className="absolute bottom-[10%] left-[40%] text-xs font-black text-amber-200 sm:text-base">GIST HOUSE ARENA</div>
                <div className="absolute left-[4%] top-[5%] rounded-lg bg-black/35 px-3 py-2 text-[10px] font-bold text-white/90 backdrop-blur">THE HOUSE IS OPEN</div>
                <div className="absolute right-[4%] top-[5%] rounded-lg bg-amber-400 px-3 py-2 text-[10px] font-black text-[#111b43]">15 HOUSEMATES</div>
              </div>
              <div className="grid grid-cols-3 gap-2 px-1 pt-3 text-center text-[10px] font-bold sm:text-xs">
                <div className="rounded-lg bg-white/10 p-2">⌂ Living room</div><div className="rounded-lg bg-white/10 p-2">♜ The arena</div><div className="rounded-lg bg-white/10 p-2">★ Eviction stage</div>
              </div>
            </div>
          </div>
        </div>
      </section>

      <section className="mx-auto grid max-w-7xl gap-4 px-5 pb-16 sm:grid-cols-3 sm:px-8">
        {rooms.map(([title, description, icon]) => (
          <article key={title} className="rounded-2xl border border-blue-200/20 bg-gradient-to-br from-[#102b69] to-[#09183f] p-5 shadow-xl shadow-black/20">
            <div className="mb-3 text-3xl text-amber-300">{icon}</div>
            <h2 className="text-lg font-extrabold">{title}</h2>
            <p className="mt-2 text-sm leading-6 text-blue-100/70">{description}</p>
          </article>
        ))}
      </section>
      <footer className="border-t border-white/10 px-5 py-6 text-center text-xs text-blue-100/50">Gist House · Watch • Interact • Support</footer>
    </main>
  );
}
