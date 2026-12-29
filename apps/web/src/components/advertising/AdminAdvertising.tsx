"use client";

import { useCallback, useEffect, useState } from "react";
import Link from "next/link";
import { createClient } from "../../lib/supabase/client";

type Placement = {
  id: string; code: string; name: string; location: string; description: string;
  format: "static" | "carousel"; width_px: number | null; height_px: number | null;
  inventory_quantity: number; carousel_max_items: number | null;
  carousel_interval_seconds: number | null; weekly_price_ngn: number;
  season_price_ngn: number; active: boolean; display_order: number;
};
const money = (n: number) => new Intl.NumberFormat("en-NG", {style:"currency",currency:"NGN",maximumFractionDigits:0}).format(n || 0);

export default function AdminAdvertising(){
  const [rows,setRows]=useState<Placement[]>([]);
  const [busy,setBusy]=useState("");
  const [error,setError]=useState("");
  const [notice,setNotice]=useState("");
  const [loading,setLoading]=useState(true);
  const load=useCallback(async()=>{
    setLoading(true);setError("");
    const {data,error:e}=await createClient().from("ad_placements").select("*").order("display_order");
    if(e)setError(e.message);else setRows((data??[]) as Placement[]);
    setLoading(false);
  },[]);
  useEffect(()=>{void load()},[load]);
  function patch(id:string, values:Partial<Placement>){
    setRows(current=>current.map(row=>row.id===id?{...row,...values}:row));
  }
  async function save(row:Placement){
    setBusy(row.id);setError("");setNotice("");
    const payload={
      width_px:row.width_px && row.width_px>0?row.width_px:null,
      height_px:row.height_px && row.height_px>0?row.height_px:null,
      inventory_quantity:row.inventory_quantity,
      carousel_max_items:row.format==="carousel"?row.carousel_max_items:null,
      carousel_interval_seconds:row.format==="carousel"?row.carousel_interval_seconds:null,
      weekly_price_ngn:row.weekly_price_ngn,
      season_price_ngn:row.season_price_ngn,
      active:row.active,
      updated_at:new Date().toISOString()
    };
    const {error:e}=await createClient().from("ad_placements").update(payload).eq("id",row.id);
    if(e)setError(e.message);else setNotice(row.name+" saved.");
    setBusy("");
  }
  return <main className="min-h-screen bg-slate-950 px-4 py-8 text-white sm:px-8">
    <div className="mx-auto max-w-6xl">
      <div className="mb-7 flex flex-wrap items-center justify-between gap-4">
        <div><Link href="/" className="text-sm text-amber-300">← Gist House</Link><p className="mt-5 text-xs font-bold uppercase tracking-[.2em] text-amber-300">Revenue management</p><h1 className="mt-1 text-3xl font-black">Advertising inventory</h1><p className="mt-2 max-w-2xl text-sm text-slate-300">Manage sponsor placements, creative sizes, available slots and NGN rates. Changes are protected by database admin policies.</p></div>
        <button onClick={()=>void load()} className="rounded-lg border border-white/20 px-4 py-2 text-sm">Refresh</button>
      </div>
      <div className="mb-5 grid gap-3 sm:grid-cols-3">
        <div className="rounded-xl border border-white/10 bg-white/5 p-4"><p className="text-xs text-slate-400">Placement categories</p><p className="mt-1 text-2xl font-bold">{rows.length}</p></div>
        <div className="rounded-xl border border-white/10 bg-white/5 p-4"><p className="text-xs text-slate-400">Active categories</p><p className="mt-1 text-2xl font-bold">{rows.filter(x=>x.active).length}</p></div>
        <div className="rounded-xl border border-white/10 bg-white/5 p-4"><p className="text-xs text-slate-400">Carousel categories</p><p className="mt-1 text-2xl font-bold">{rows.filter(x=>x.format==="carousel").length}</p></div>
      </div>
      {loading&&<p className="py-8 text-sm text-slate-300">Loading inventory…</p>}
      {error&&<p role="alert" className="mb-4 rounded-lg border border-red-400/30 bg-red-950/40 p-3 text-sm text-red-200">{error}</p>}
      {notice&&<p role="status" className="mb-4 rounded-lg border border-emerald-400/30 bg-emerald-950/40 p-3 text-sm text-emerald-200">{notice}</p>}
      <div className="space-y-4">
        {rows.map(row=><article key={row.id} className="rounded-2xl border border-white/10 bg-slate-900 p-4 sm:p-5">
          <div className="mb-4 flex flex-wrap items-start justify-between gap-3"><div><div className="flex flex-wrap items-center gap-2"><h2 className="text-lg font-bold">{row.name}</h2><span className="rounded-full bg-white/10 px-2 py-1 text-[10px] uppercase tracking-wider text-slate-300">{row.format}</span></div><p className="mt-1 text-xs text-slate-400">{row.location} · {row.code}</p><p className="mt-1 text-sm text-slate-300">{row.description}</p></div><label className="flex items-center gap-2 text-sm"><input aria-label={"Activate "+row.name} type="checkbox" checked={row.active} onChange={e=>patch(row.id,{active:e.target.checked})}/> Active</label></div>
          <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
            <label className="text-xs text-slate-400">Creative width (px)<input type="number" min="1" placeholder="Set measured width" value={row.width_px??""} onChange={e=>patch(row.id,{width_px:e.target.value?Number(e.target.value):null})} className="mt-1 min-h-11 w-full rounded-lg border border-white/15 bg-slate-950 px-3 text-sm text-white"/></label>
            <label className="text-xs text-slate-400">Creative height (px)<input type="number" min="1" placeholder="Set measured height" value={row.height_px??""} onChange={e=>patch(row.id,{height_px:e.target.value?Number(e.target.value):null})} className="mt-1 min-h-11 w-full rounded-lg border border-white/15 bg-slate-950 px-3 text-sm text-white"/></label>
            <label className="text-xs text-slate-400">Sellable slots<input type="number" min="1" value={row.inventory_quantity} onChange={e=>patch(row.id,{inventory_quantity:Math.max(1,Number(e.target.value))})} className="mt-1 min-h-11 w-full rounded-lg border border-white/15 bg-slate-950 px-3 text-sm text-white"/></label>
            <label className="text-xs text-slate-400">Weekly price (NGN)<input type="number" min="0" step="100" value={row.weekly_price_ngn} onChange={e=>patch(row.id,{weekly_price_ngn:Math.max(0,Number(e.target.value))})} className="mt-1 min-h-11 w-full rounded-lg border border-white/15 bg-slate-950 px-3 text-sm text-white"/></label>
            <label className="text-xs text-slate-400">Full-season price (NGN)<input type="number" min="0" step="100" value={row.season_price_ngn} onChange={e=>patch(row.id,{season_price_ngn:Math.max(0,Number(e.target.value))})} className="mt-1 min-h-11 w-full rounded-lg border border-white/15 bg-slate-950 px-3 text-sm text-white"/></label>
            {row.format==="carousel"&&<><label className="text-xs text-slate-400">Max creatives<input type="number" min="2" value={row.carousel_max_items??5} onChange={e=>patch(row.id,{carousel_max_items:Math.max(2,Number(e.target.value))})} className="mt-1 min-h-11 w-full rounded-lg border border-white/15 bg-slate-950 px-3 text-sm text-white"/></label><label className="text-xs text-slate-400">Seconds per creative<input type="number" min="3" value={row.carousel_interval_seconds??6} onChange={e=>patch(row.id,{carousel_interval_seconds:Math.max(3,Number(e.target.value))})} className="mt-1 min-h-11 w-full rounded-lg border border-white/15 bg-slate-950 px-3 text-sm text-white"/></label></>}
          </div>
          <div className="mt-4 flex flex-wrap items-center justify-between gap-3 border-t border-white/10 pt-4"><p className="text-xs text-slate-400">Weekly: {money(row.weekly_price_ngn)} · Full season: {money(row.season_price_ngn)}</p><button disabled={busy===row.id} onClick={()=>void save(row)} className="min-h-11 rounded-lg bg-amber-400 px-5 text-sm font-extrabold text-slate-950 disabled:opacity-50">{busy===row.id?"Saving…":"Save placement"}</button></div>
        </article>)}
      </div>
      <p className="mt-6 text-xs leading-5 text-slate-500">Keep a placement inactive until its creative dimensions and rates are confirmed. Carousel settings control rotation capacity; they do not imply a booking or payment has been received.</p>
    </div>
  </main>
}
