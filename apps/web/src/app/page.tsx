import Link from "next/link";

export default function Home() {
  return (
    <main className="min-h-screen overflow-hidden bg-[#06143b] text-white">
      <header className="relative z-10 mx-auto flex max-w-7xl items-center justify-between px-5 py-5 sm:px-8">
        <Link href="/" className="text-3xl font-black tracking-tight">Gist <span className="text-amber-400">House</span></Link>
        <nav className="flex items-center gap-2 sm:gap-3">
          <Link href="/watch" className="rounded-xl border border-amber-300/60 px-4 py-2 text-sm font-semibold text-amber-200 hover:bg-white/10">Watch as guest</Link>
          <Link href="/login" className="rounded-xl border border-white/30 px-4 py-2 text-sm font-semibold hover:bg-white/10">Sign in</Link>
          <Link href="/signup" className="rounded-xl bg-gradient-to-b from-amber-300 to-orange-500 px-4 py-2 text-sm font-extrabold text-[#1b1740]">Sign up</Link>
        </nav>
      </header>
      <section className="relative mx-auto grid max-w-7xl items-center gap-8 px-5 pb-16 pt-8 lg:grid-cols-[.8fr_1.2fr] sm:px-8">
        <div className="z-10 max-w-xl">
          <p className="mb-4 inline-flex rounded-full border border-amber-300/40 bg-amber-300/10 px-4 py-2 text-xs font-bold uppercase tracking-[.2em] text-amber-200">Watch free · Join to participate</p>
          <h1 className="text-5xl font-black leading-[.98] tracking-tight sm:text-6xl lg:text-7xl">The house is <span className="text-amber-400">always talking.</span></h1>
          <p className="mt-6 text-base leading-7 text-blue-100/80 sm:text-lg">Follow the public action inside Gist House. You can watch without an account. Sign up or sign in to vote, chat, rate meals and take part.</p>
          <div className="mt-8 flex flex-wrap gap-3">
            <Link href="/watch" className="rounded-xl bg-gradient-to-b from-amber-300 to-orange-500 px-7 py-4 font-extrabold text-[#1b1740]">Watch as guest →</Link>
            <Link href="/signup" className="rounded-xl border border-white/35 bg-white/5 px-7 py-4 font-bold text-white">Create account</Link>
          </div>
          <p className="mt-4 text-xs text-blue-100/55">Watching is open to everyone. Participation requires an account.</p>
        </div>
        <div className="relative overflow-hidden rounded-[2rem] border border-amber-200/40 bg-[radial-gradient(ellipse_at_50%_70%,#b87943_0%,#1b4a55_30%,#122c68_65%,#071638_100%)] p-4 shadow-2xl">
          <div className="relative grid min-h-[360px] place-items-center overflow-hidden rounded-2xl border border-white/15 bg-[linear-gradient(145deg,rgba(12,27,66,.2),rgba(7,16,42,.65))]">
            <div className="text-center">
              <div className="text-8xl text-amber-300">⌂</div>
              <p className="mt-4 text-3xl font-black tracking-widest text-amber-200">GIST HOUSE</p>
              <p className="mt-2 text-xs font-bold uppercase tracking-[.25em] text-white/70">The house · The people · The drama</p>
            </div>
            <div className="absolute bottom-4 left-4 rounded-lg bg-black/40 px-3 py-2 text-xs font-bold">15 HOUSEMATES</div>
            <div className="absolute right-4 top-4 rounded-full bg-red-600 px-3 py-1 text-[10px] font-black">● LIVE SHOW</div>
          </div>
        </div>
      </section>
    </main>
  );
}
