import Link from "next/link";

const rooms = [
  { name: "Living Room", tag: "Live conversations", icon: "🛋️", tone: "from-blue-500 to-indigo-700" },
  { name: "Kitchen", tag: "Meals & pantry", icon: "🍲", tone: "from-orange-400 to-rose-600" },
  { name: "Garden", tag: "Outdoor moments", icon: "🌴", tone: "from-emerald-400 to-green-800" },
  { name: "Arena", tag: "Games & challenges", icon: "🏆", tone: "from-violet-500 to-blue-800" },
  { name: "Bedroom", tag: "Housemate space", icon: "🛏️", tone: "from-sky-400 to-blue-800" },
  { name: "Eviction Stage", tag: "Live show moments", icon: "👑", tone: "from-red-500 to-orange-700" },
];

const sponsors = ["TV Wall", "Kitchen & Pantry", "Garden Billboard", "Bedroom Screen", "Arena Branding", "Eviction Stage", "Entrance", "App Banners"];

function RoomCard({ room }: { room: (typeof rooms)[number] }) {
  return <Link href="/live" className="room-card group">
    <div className={`room-art bg-gradient-to-br ${room.tone}`}><span>{room.icon}</span><i /></div>
    <div className="room-copy"><strong>{room.name}</strong><small>{room.tag}</small></div>
  </Link>;
}

export default function Home() {
  return <main className="house-shell">
    <header className="house-nav">
      <Link href="/" className="brand-mark"><span className="brand-crown">♛</span><span>Gist <b>House</b></span></Link>
      <nav className="desktop-nav"><a href="#rooms">Explore rooms</a><a href="#sponsors">Sponsors</a><Link href="/live">Live house</Link></nav>
      <Link href="/login" className="nav-signin">Sign in <span>↗</span></Link>
    </header>

    <section className="house-hero">
      <div className="hero-copy">
        <p className="eyebrow"><span className="live-dot" /> THE HOUSE IS YOURS TO WATCH</p>
        <h1>Welcome to<br/><em>Gist House.</em></h1>
        <p className="hero-lede">Watch the drama. Follow the housemates. Catch every moment from one place.</p>
        <div className="hero-actions"><Link href="/live" className="button-primary">Enter the live house <span>→</span></Link><Link href="/login" className="button-quiet">Housemate / Admin sign in</Link></div>
        <div className="hero-stats"><div><strong>15</strong><span>Housemates</span></div><div><strong>24/7</strong><span>House action</span></div><div><strong>1</strong><span>Gist House</span></div></div>
      </div>
      <div className="house-scene" aria-label="Illustrated overview of the Gist House rooms">
        <div className="scene-sky"><span className="scene-palm palm-one">🌴</span><span className="scene-palm palm-two">🌴</span><span className="scene-star">✦</span></div>
        <div className="scene-back">
          <div className="scene-room scene-bedroom"><small>BEDROOMS</small><span>🛏️</span></div>
          <div className="scene-room scene-diary"><small>DIARY ROOM</small><span>🎙️</span></div>
          <div className="scene-room scene-kitchen"><small>KITCHEN</small><span>🍲</span></div>
        </div>
        <div className="scene-lawn"><div className="scene-garden">🌿 GARDEN</div><div className="scene-arena"><span>♛</span><b>GIST HOUSE</b><small>THE ARENA</small></div><div className="scene-stage">👑<b>EVICTION STAGE</b></div></div>
        <div className="scene-front"><span>MAIN HOUSE</span><span>✦</span><span>LIVE • INTERACT • SUPPORT</span></div>
        <div className="scene-caption"><span className="live-dot" /> YOUR HOUSE. YOUR SHOW.</div>
      </div>
    </section>

    <section className="role-grid" aria-label="Choose your Gist House experience">
      <Link href="/live" className="role-card viewer-role"><span className="role-icon">◉</span><div><strong>Viewer View</strong><p>Watch the live house, follow the story and join the viewer conversation.</p><small>Explore as a viewer →</small></div></Link>
      <Link href="/login" className="role-card housemate-role"><span className="role-icon">⌂</span><div><strong>Housemate View</strong><p>Your space for games, chores, cooking and housemate chat.</p><small>Housemate sign in →</small></div></Link>
      <Link href="/login" className="role-card admin-role"><span className="role-icon">♛</span><div><strong>Admin View</strong><p>Manage the house, weekly schedule, events and sponsor placements.</p><small>Admin sign in →</small></div></Link>
    </section>

    <section id="rooms" className="section-block">
      <div className="section-heading"><div><p className="eyebrow">STEP INSIDE</p><h2>Explore the house</h2></div><Link href="/live">Open live house ↗</Link></div>
      <div className="room-grid">{rooms.map(room => <RoomCard key={room.name} room={room}/>)}</div>
    </section>

    <section id="sponsors" className="sponsor-strip">
      <div><p className="eyebrow">YOUR BRAND. OUR AUDIENCE.</p><h2>Put your brand in the heart of the show.</h2><p>House placements designed to bring brands into the Gist House experience.</p></div>
      <div className="sponsor-placements">{sponsors.map((name,i)=><span key={name}><b>{String(i+1).padStart(2,"0")}</b>{name}</span>)}</div>
      <Link href="mailto:partnerships@gisthouse.ng" className="sponsor-cta">Partner with Gist House <span>→</span></Link>
    </section>

    <footer className="house-footer"><Link href="/" className="brand-mark"><span className="brand-crown">♛</span><span>Gist <b>House</b></span></Link><span>Watch • Interact • Support</span><span>© Gist House</span></footer>
  </main>;
}
