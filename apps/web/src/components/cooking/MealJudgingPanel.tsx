"use client";
import { useEffect, useMemo, useState } from "react";
type Scores={taste:number;portions:number;budget:number;creativity:number};
type Props={sessionId:string;closesAt:string|null;initialRating?:Scores|null;onSubmit:(scores:Scores)=>Promise<void>};
const categories:(keyof Scores)[]=["taste","portions","budget","creativity"];
export function MealJudgingPanel({sessionId,closesAt,initialRating,onSubmit}:Props){
 const [scores,setScores]=useState<Scores>(initialRating??{taste:5,portions:5,budget:5,creativity:5});
 const [remaining,setRemaining]=useState(0);const [busy,setBusy]=useState(false);const [message,setMessage]=useState("");
 useEffect(()=>{setScores(initialRating??{taste:5,portions:5,budget:5,creativity:5})},[sessionId,initialRating?.taste,initialRating?.portions,initialRating?.budget,initialRating?.creativity]);
 useEffect(()=>{if(!closesAt)return;const tick=()=>setRemaining(Math.max(0,Math.ceil((new Date(closesAt).getTime()-Date.now())/1000)));tick();const id=window.setInterval(tick,1000);return()=>window.clearInterval(id)},[closesAt]);
 const closed=remaining===0;const clock=useMemo(()=>Math.floor(remaining/60)+":"+String(remaining%60).padStart(2,"0"),[remaining]);
 async function submit(){setBusy(true);setMessage("");try{await onSubmit(scores);setMessage("Your rating has been saved. You can update it before time runs out.")}catch(e){setMessage(e instanceof Error?e.message:"Could not save rating.")}finally{setBusy(false)}}
 return <section aria-label="Meal judging" className="space-y-4 rounded-2xl border p-4"><header className="flex justify-between gap-3"><div><h2 className="font-semibold">Judge this meal</h2><p className="text-sm text-neutral-600">Rate each category from 0 to 10.</p></div><strong aria-live="polite">{closed?"Closed":clock}</strong></header>{categories.map(k=><label key={k} className="block"><span className="flex justify-between capitalize"><span>{k}</span><b>{scores[k]}/10</b></span><input className="w-full" type="range" aria-label={k+" rating"} min="0" max="10" step="1" disabled={closed||busy} value={scores[k]} onChange={e=>setScores(s=>({...s,[k]:Number(e.target.value)}))}/></label>)}<button className="w-full rounded-xl bg-black p-3 text-white disabled:opacity-40" disabled={closed||busy} onClick={submit}>{busy?"Saving…":initialRating?"Update my rating":"Submit my rating"}</button><p aria-live="polite" className="text-sm">{message||"One rating per viewer. You can change it until the timer ends."}</p></section>
}
