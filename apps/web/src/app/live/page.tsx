"use client";
import Link from "next/link";

const rooms = [["🛋️","Living Room"],["🍲","Kitchen"],["🌴","Garden"],["🏆","Arena"],["🛏️","Bedroom"],["👑","Eviction Stage"]];

export default function LiveHousePage(){
  return <main className="live-shell">
    <header className="live-topbar">
      <Link href="/" className="brand-mark"><span className="brand-crown">♛</span><span>Gist <b>House</b></span></Link>
      <nav><Link className="active" href="/live">⌂ <span>Live</span></Link><Link href="/meals">▥ <span>Vote & Meals</span></Link><a href="#highlights">▣ <span>Highlights</span></a><a href="#housemates">♙ <span>Housemates</span></a><a href="#news">▤ <span>News</span></a></nav>
      <Link href="/login" className="viewer-profile"><span>👤</span> Guest Viewer <b>⌄</b></Link>
    </header>
    <div className="live-content">
      <section className="live-main">
        <div className="live-stage">
          <div className="live-stage-top"><span><i/> HOUSE PREVIEW</span><span>GIST HOUSE • LIVE EXPERIENCE</span></div>
          <div className="live-stage-art">
            <div className="live-room-back"><div>📺<small>MAIN LOUNGE</small></div><div>🪴<small>HOUSE LIFE</small></div><div>🛋️<small>GIST CORNER</small></div></div>
            <div className="live-room-sofa">🛋️</div><div className="live-tv">♛<b>GIST HOUSE</b></div>
            <div className="live-stage-label">YOUR FRONT ROW SEAT TO THE HOUSE</div>
          </div>
          <div className="live-stage-foot"><span>◉ House view preview</span><span>Choose a room below to explore</span></div>
        </div>
        <div className="sponsor-banner"><div className="sponsor-brand">GIST HOUSE <b>PARTNER SPOTLIGHT</b></div><div><strong>Your brand belongs in the story.</strong><small>Discover house sponsorship and placement opportunities.</small></div><Link href="/#sponsors">Explore partnerships →</Link></div>
        <section className="live-rooms"><div className="live-section-title"><div><small>MOVE AROUND THE HOUSE</small><h2>Explore rooms</h2></div><Link href="/">House overview ↗</Link></div><div className="live-room-grid">{rooms.map(([icon,name],i)=><Link href="/live" key={name} className={i===0?"live-room-card selected":"live-room-card"}><span>{icon}</span><b>{name}</b></Link>)}</div></section>
      </section>
      <aside className="live-sidebar">
        <section className="chat-preview"><div className="chat-tabs"><span className="chat-active">☷ Viewer chat</span><Link href="/meals">▥ Meals</Link><span>ⓘ Info</span></div>
          <div className="chat-empty"><span className="chat-bubble">☷</span><h2>Join the conversation</h2><p>Viewer chat will appear here when the Stage 7 messaging service is connected to your live season.</p><Link href="/login">Sign in to your account →</Link></div>
          <div className="chat-compose"><span>☺</span><input aria-label="Chat message" placeholder="Chat is not connected yet" disabled/><button disabled aria-label="Send message">➤</button></div>
        </section>
        <section className="quick-links"><h3>⚡ Quick links</h3><Link href="/meals">▣ Judge the house meal <span>›</span></Link><a href="#highlights">▶ Watch highlights <span>›</span></a><a href="#housemates">♙ Meet the housemates <span>›</span></a><a href="#schedule">▦ View schedule <span>›</span></a></section>
        <section className="live-sponsor"><small>THE HOUSE EXPERIENCE</small><div>♛</div><strong>Gist House</strong><p>Watch • Interact • Support</p></section>
      </aside>
    </div>
    <footer className="live-footer"><Link href="/">← Back to house overview</Link><span>Gist House • Viewer experience</span></footer>
  </main>;
}