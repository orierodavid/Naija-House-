"use client";
import {useEffect,useMemo,useState} from "react";
import {createClient} from "../../lib/supabase/client";
type Creative={placement_id:string;placement_code:string;placement_name:string;location:string;format:"static"|"carousel";carousel_interval_seconds:number|null;campaign_name:string;creative_asset_url:string};
export default function SponsorCarousels({placementCode}:{placementCode:string}){
 const [items,setItems]=useState<Creative[]>([]);const [index,setIndex]=useState(0);
 useEffect(()=>{let alive=true;void createClient().rpc("get_public_ad_creatives").then(({data})=>{if(alive&&Array.isArray(data))setItems(data as Creative[])});return()=>{alive=false}},[]);
 const creatives=useMemo(()=>items.filter(x=>x.placement_code===placementCode),[items,placementCode]);
 const interval=Math.max(3,creatives[index]?.carousel_interval_seconds??6)*1000;
 useEffect(()=>{if(creatives.length<2)return;const timer=window.setInterval(()=>setIndex(v=>(v+1)%creatives.length),interval);return()=>window.clearInterval(timer)},[creatives.length,interval]);
 useEffect(()=>setIndex(0),[placementCode,creatives.length]);
 if(!creatives.length)return null;
 const item=creatives[index%creatives.length];
 return <section aria-label={item.placement_name+" sponsor carousel"} className="overflow-hidden rounded-xl border border-amber-300/20 bg-[#091a37]">
  <div className="flex items-center justify-between gap-2 border-b border-white/10 px-3 py-2"><span className="text-[10px] font-bold uppercase tracking-[.18em] text-amber-200">Sponsored · {item.placement_name}</span><span className="text-[10px] text-blue-100/45">{index+1}/{creatives.length}</span></div>
  <a href={item.creative_asset_url} target="_blank" rel="noopener noreferrer" className="block">
   <div className="relative aspect-[16/5] min-h-[100px] bg-black/30"><img src={item.creative_asset_url} alt={item.campaign_name+" sponsor creative"} className="h-full w-full object-contain" loading="lazy"/></div>
   <div className="px-3 py-2"><p className="text-xs font-bold text-white">{item.campaign_name}</p><p className="mt-0.5 text-[10px] text-blue-100/45">Paid partner · {item.location}</p></div>
  </a>
 </section>
}
