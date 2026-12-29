"use client";

import { useState } from "react";
import Link from "next/link";
import { createClient } from "../../lib/supabase/client";

export default function SignupPage() {
  const supabase = createClient();
  const [username, setUsername] = useState("");
  const [email, setEmail] = useState("");
  const [password, setPassword] = useState("");
  const [acceptedTerms, setAcceptedTerms] = useState(false);
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState("");
  const [error, setError] = useState("");

  async function submit(event: React.FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setBusy(true);
    setMessage("");
    setError("");

    const cleanUsername = username.trim();
    if (!acceptedTerms) {
      setBusy(false);
      setError("You must accept the Terms and Conditions to create an account.");
      return;
    }

    const { error: signupError } = await supabase.auth.signUp({
      email: email.trim(),
      password,
      options: {
        data: {
          username: cleanUsername,
          terms_accepted_at: new Date().toISOString(),
        },
      },
    });

    setBusy(false);
    if (signupError) {
      setError(signupError.message);
      return;
    }
    setMessage("Your account request has been created. Check your email if confirmation is enabled.");
  }

  return (
    <main className="flex min-h-screen items-center justify-center bg-[#06143b] px-5 py-10 text-white">
      <section className="w-full max-w-md rounded-3xl border border-white/15 bg-[#10265e] p-7 shadow-2xl">
        <Link href="/" className="text-sm font-bold text-amber-300">← Gist House</Link>
        <h1 className="mt-5 text-3xl font-black">Join Gist House</h1>
        <p className="mt-2 text-sm text-blue-100/70">Create a free viewer account to vote, chat, rate meals and participate. Housemate and admin access is assigned separately.</p>
        <form className="mt-6 space-y-4" onSubmit={submit}>
          <label className="block text-sm font-semibold">Username
            <input className="mt-2 w-full rounded-xl border border-white/15 bg-[#071638] p-3 text-white outline-none focus:border-amber-300" type="text" autoComplete="username" minLength={3} maxLength={30} pattern="[A-Za-z0-9_]+" title="Use 3–30 letters, numbers or underscores." required value={username} onChange={e => setUsername(e.target.value)} />
          </label>
          <label className="block text-sm font-semibold">Email
            <input className="mt-2 w-full rounded-xl border border-white/15 bg-[#071638] p-3 text-white outline-none focus:border-amber-300" type="email" autoComplete="email" required value={email} onChange={e => setEmail(e.target.value)} />
          </label>
          <label className="block text-sm font-semibold">Password
            <input className="mt-2 w-full rounded-xl border border-white/15 bg-[#071638] p-3 text-white outline-none focus:border-amber-300" type="password" minLength={8} autoComplete="new-password" required value={password} onChange={e => setPassword(e.target.value)} />
          </label>
          <label className="flex items-start gap-3 text-sm text-blue-100/90">
            <input className="mt-1 h-4 w-4 shrink-0 accent-amber-400" type="checkbox" required checked={acceptedTerms} onChange={e => setAcceptedTerms(e.target.checked)} />
            <span>I accept the Terms and Conditions.</span>
          </label>
          <button className="w-full rounded-xl bg-gradient-to-b from-amber-300 to-orange-500 p-3 font-extrabold text-[#1b1740] disabled:opacity-60" disabled={busy || !acceptedTerms}>{busy ? "Creating account…" : "Sign up"}</button>
        </form>
        {error && <p role="alert" className="mt-4 text-sm text-red-300">{error}</p>}
        {message && <p role="status" className="mt-4 text-sm text-emerald-200">{message}</p>}
        <p className="mt-5 text-sm text-blue-100/70">Already registered? <Link href="/login" className="font-bold text-amber-300 underline">Sign in</Link></p>
      </section>
    </main>
  );
}
