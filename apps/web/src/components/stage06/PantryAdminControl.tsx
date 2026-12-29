"use client";

import {useCallback,useEffect,useState} from "react";
import {createClient} from "../../lib/supabase/client";

type Item={id:string;slug:string;name:string;unit:string;active:boolean;price:number|null};

export function PantryAdminControl(){
 const [items,setItems]=useState<Item[]>([]);
 const [name,setName]=useState("");
 const [unit,setUnit]=useState("kg");
 const [price,setPrice]=useState("");
 const [editing,setEditing]=useState<Record<string,string>>({});
 const [busy,setBusy]=useState(false);
 const [error,setError]=useState("");
 const [notice,setNotice]=useState("");
 const load=useCallback(async()=>{
  const db=createClient();
  const [{data:rows,error:a},{data:prices,error:b}]=await Promise.all([
   db.from("pantry_items").select("id,slug,name,unit,active").order("name"),
   db.from("pantry_prices").select("pantry_item_id,price_ngn,effective_from").order("effective_from",{ascending:false})
  ]);
  if(a)throw a;if(b)throw b;
  const latest=new Map<string,number>();
  for(const p of prices||[])if(!latest.has(p.pantry_item_id))latest.set(p.pantry_item_id,Number(p.price_ngn));
  setItems((rows||[]).map((x:any)=>({...x,price:latest.get(x.id)??null})));
 },[]);
 useEffect(()=>{void load().catch(e=>setError(e instanceof Error?e.message:"Could not load pantry."));},[load]);
 async function saveNew(){
  if(!name.trim()||!unit.trim()||price.trim()===""||!Number.isFinite(Number(price))||Number(price)<0){setError("Enter an item name, unit and valid non-negative NGN price.");return;}
  setBusy(true);setError("");setNotice("");
  try{
   const db=createClient();
   const slug=name.trim().toLowerCase().normalize("NFKD").replace(/[^a-z0-9]+/g,"-").replace(/^-|-$/g,"");
   const {data,error}=await db.from("pantry_items").insert({slug,name:name.trim(),unit:unit.trim(),active:true}).select("id").single();
   if(error)throw error;
   const {error:priceError}=await db.from("pantry_prices").insert({pantry_item_id:data.id,price_ngn:Number(price)});
   if(priceError)throw priceError;
   setName("");setPrice("");setNotice("Pantry item and starting price added.");await load();
  }catch(e){setError(e instanceof Error?e.message:"Could not add pantry item.");}
  finally{setBusy(false);}
 }
 async function updatePrice(id:string){
  const value=editing[id];
  if(value===undefined||value.trim()===""||!Number.isFinite(Number(value))||Number(value)<0){setError("Enter a valid non-negative price.");return;}
  setBusy(true);setError("");setNotice("");
  try{
   const {error}=await createClient().from("pantry_prices").insert({pantry_item_id:id,price_ngn:Number(value)});
   if(error)throw error;
   setEditing(v=>({...v,[id]:""}));setNotice("New price saved. Older price history is retained.");await load();
  }catch(e){setError(e instanceof Error?e.message:"Could not update price.");}
  finally{setBusy(false);}
 }
 async function toggleActive(item:Item){
  setBusy(true);setError("");setNotice("");
  try{
   const {error}=await createClient().from("pantry_items").update({active:!item.active}).eq("id",item.id);
   if(error)throw error;
   setNotice(item.active?"Pantry item deactivated. Existing price history is retained.":"Pantry item activated.");await load();
  }catch(e){setError(e instanceof Error?e.message:"Could not update pantry item.");}
  finally{setBusy(false);}
 }
 return <section className="space-y-3 rounded-xl border p-3">
  <div><h3 className="font-semibold">Pantry catalogue & prices</h3><p className="text-xs text-neutral-500">Prices are in NGN. Price changes create history rows; existing cooking sessions keep their saved price snapshots.</p></div>
  {error&&<p role="alert" className="text-sm text-red-700">{error}</p>}
  {notice&&<p role="status" className="text-sm text-green-700">{notice}</p>}
  <div className="grid grid-cols-2 gap-2">
   <label className="col-span-2 text-sm">New item<input className="mt-1 w-full rounded-lg border p-2" value={name} onChange={e=>setName(e.target.value)} placeholder="e.g. Fresh tomatoes"/></label>
   <label className="text-sm">Unit<input className="mt-1 w-full rounded-lg border p-2" value={unit} onChange={e=>setUnit(e.target.value)} placeholder="kg, paint, basket"/></label>
   <label className="text-sm">Price (₦)<input className="mt-1 w-full rounded-lg border p-2" type="number" min="0" step="0.01" value={price} onChange={e=>setPrice(e.target.value)}/></label>
   <button disabled={busy} onClick={()=>void saveNew()} className="col-span-2 rounded-lg bg-black p-2 text-sm font-medium text-white disabled:opacity-50">Add pantry item</button>
  </div>
  <div className="space-y-2">
   {items.map(item=><article key={item.id} className="space-y-2 rounded-lg bg-neutral-50 p-3">
    <div className="flex items-start justify-between gap-2"><div><p className="font-medium">{item.name} <span className="text-xs font-normal text-neutral-500">/ {item.unit}</span></p><p className="text-xs text-neutral-500">{item.price===null?"No price": "Current price: ₦"+item.price.toLocaleString("en-NG")}</p></div><button disabled={busy} onClick={()=>void toggleActive(item)} className="rounded-lg border px-2 py-1 text-xs">{item.active?"Deactivate":"Activate"}</button></div>
    <div className="flex gap-2"><input className="min-w-0 flex-1 rounded-lg border p-2 text-sm" type="number" min="0" step="0.01" placeholder="New price (₦)" value={editing[item.id]??""} onChange={e=>setEditing(v=>({...v,[item.id]:e.target.value}))}/><button disabled={busy} onClick={()=>void updatePrice(item.id)} className="rounded-lg border px-3 text-sm disabled:opacity-50">Save price</button></div>
   </article>)}
  </div>
 </section>;
}
