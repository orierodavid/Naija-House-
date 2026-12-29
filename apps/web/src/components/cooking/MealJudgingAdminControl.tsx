"use client";
import {useState} from "react";
export function MealJudgingAdminControl({onOpen}:{onOpen:()=>Promise<string>}) {
 const [busy,setBusy]=useState(false);const [closes,setCloses]=useState<string|null>(null);const [error,setError]=useState("");
 async function open(){setBusy(true);setError("");try{setCloses(await onOpen())}catch(e){const message=e instanceof Error?e.message:typeof e==="object"&&e!==null?JSON.stringify(e):String(e);setError(message?.trim()||"Could not open judging (no error detail returned)")}finally{setBusy(false)}}
 return <section className="rounded-xl border p-4 space-y-2"><h2 className="font-semibold">Viewer meal judging</h2><p className="text-sm text-neutral-600">Open a 30-minute window (or the current admin-configured duration).</p><button type="button" disabled={busy} onClick={open} className="rounded-xl bg-black text-white p-3 disabled:opacity-50">{busy?"Opening…":"Open viewer judging"}</button>{closes&&<p className="text-sm">Judging closes at {new Date(closes).toLocaleString()}</p>}{error&&<p role="alert" className="text-sm text-red-700">{error}</p>}</section>
}
