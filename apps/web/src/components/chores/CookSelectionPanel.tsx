"use client";

import {useEffect,useMemo,useState} from "react";
import type {ActiveHousemateOption,CookSelectionStatus,CookSelectionWindow} from "../../../../../packages/shared/src/chores/types";
import {canChooseCook,cookSelectionSecondsRemaining} from "../../../../../packages/shared/src/chores/types";

type Props={
 window:CookSelectionWindow;
 viewerUserId:string;
 activeHousemates:ActiveHousemateOption[];
 onChooseCook:(housemateUserId:string)=>Promise<{status:CookSelectionStatus;cook_user_id?:string|null}>;
};

function formatTime(seconds:number){
 const minutes=Math.floor(seconds/60);
 const remainder=seconds%60;
 return `${String(minutes).padStart(2,"0")}:${String(remainder).padStart(2,"0")}`;
}

export function CookSelectionPanel({window,viewerUserId,activeHousemates,onChooseCook}:Props){
 const [now,setNow]=useState(()=>Date.now());
 const [selected,setSelected]=useState("");
 const [busy,setBusy]=useState(false);
 const [result,setResult]=useState<{status:CookSelectionStatus;cook_user_id?:string|null}|null>(null);
 const [error,setError]=useState("");
 useEffect(()=>{
  const timer=setInterval(()=>setNow(Date.now()),1000);
  return ()=>clearInterval(timer);
 },[]);
 const remaining=useMemo(()=>cookSelectionSecondsRemaining(window.closesAt,now),[window.closesAt,now]);
 const effectiveStatus=result?.status??window.status;
 const effectiveCook=result?.cook_user_id??window.cookUserId??null;
 const canSubmit=canChooseCook(window,viewerUserId,now)&&remaining>0&&!busy;
 const cookName=activeHousemates.find(x=>x.userId===effectiveCook)?.displayName??"The assigned housemate";
 async function submit(){
  if(!selected||!canSubmit)return;
  setBusy(true);setError("");
  try{setResult(await onChooseCook(selected));}
  catch(e){setError(e instanceof Error?e.message:"Could not save the cook selection. Refresh and check the roster.");}
  finally{setBusy(false);}
 }
 return <section className="space-y-3 rounded-2xl border p-4" aria-live="polite">
  <div className="flex items-start justify-between gap-3">
   <div><h2 className="font-semibold">Choose this week’s cook</h2><p className="mt-1 text-sm text-neutral-600">As HOH, you can choose any active housemate, including yourself.</p></div>
   {effectiveStatus==="pending"&&<span className="shrink-0 rounded-full bg-amber-100 px-3 py-1 text-sm font-semibold text-amber-900">{formatTime(remaining)}</span>}
  </div>
  {effectiveStatus==="pending"&&remaining>0&&viewerUserId===window.hohUserId?<>
   <label className="block text-sm font-medium">Select the cook
    <select className="mt-1 w-full rounded-xl border p-3" value={selected} onChange={e=>setSelected(e.target.value)}>
     <option value="">Choose a housemate</option>
     {activeHousemates.map(h=><option key={h.userId} value={h.userId}>{h.displayName}{h.userId===viewerUserId?" (You)":""}</option>)}
    </select>
   </label>
   <p className="text-xs text-neutral-500">If you do not choose before the timer ends, the system will randomly assign an active housemate.</p>
   <button type="button" disabled={!canSubmit||!selected} onClick={()=>void submit()} className="w-full rounded-xl bg-black p-3 font-semibold text-white disabled:opacity-40">{busy?"Saving choice…":"Confirm cook"}</button>
  </>:null}
  {effectiveStatus==="pending"&&remaining===0&&<p className="text-sm">Your choice window has ended. The automatic assignment is being processed.</p>}
  {effectiveStatus==="chosen"&&<p className="text-sm">Cook selection confirmed: <strong>{cookName}</strong> is this week’s cook.</p>}
  {effectiveStatus==="randomized"&&<p className="text-sm">The five-minute window expired. <strong>{cookName}</strong> was assigned as cook at random.</p>}
  {effectiveStatus==="failed"&&<p role="alert" className="text-sm text-red-700">Automatic cook assignment needs admin attention.</p>}
  {error&&<p role="alert" className="text-sm text-red-700">{error}</p>}
 </section>;
}
