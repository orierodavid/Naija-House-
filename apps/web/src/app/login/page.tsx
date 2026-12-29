"use client";
import {useState} from "react";
import {useRouter} from "next/navigation";
import {createClient} from "../../lib/supabase/client";
export default function LoginPage(){
  const supabase=createClient();const router=useRouter();
  const [email,setEmail]=useState("");const [password,setPassword]=useState("");
  const [busy,setBusy]=useState(false);const [error,setError]=useState("");
  async function submit(e:React.FormEvent){
    e.preventDefault();setBusy(true);setError("");
    const {data,error}=await supabase.auth.signInWithPassword({email,password});
    setBusy(false);
    if(error){setError(error.message);return}
    const role=String(data.user?.app_metadata?.role||"");
    router.push(role==="viewer"?"/meals":role==="admin"?"/admin":"/chores");
    router.refresh();
  }
  return <main className="mx-auto mt-12 max-w-sm space-y-4 p-5"><h1 className="text-2xl font-bold">Sign in to Gist House</h1><form className="space-y-3" onSubmit={submit}><label className="block text-sm">Email<input className="mt-1 w-full rounded-lg border p-3" type="email" autoComplete="email" required value={email} onChange={e=>setEmail(e.target.value)}/></label><label className="block text-sm">Password<input className="mt-1 w-full rounded-lg border p-3" type="password" autoComplete="current-password" required value={password} onChange={e=>setPassword(e.target.value)}/></label><button className="w-full rounded-xl bg-black p-3 text-white" disabled={busy}>{busy?"Signing in…":"Sign in"}</button>{error&&<p role="alert" className="text-sm text-red-700">{error}</p>}</form></main>
}