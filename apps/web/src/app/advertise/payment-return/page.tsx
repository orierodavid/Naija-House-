"use client";
import { useCallback, useEffect, useState } from "react";
import Link from "next/link";
import { useSearchParams } from "next/navigation";
import { createClient } from "../../../lib/supabase/client";
export default function AdvertisingPaymentReturn(){
 const params=useSearchParams();const reference=params.get("reference")??params.get("trxref")??"";
 const [status,setStatus]=useState<"loading"|"pending"|"success"|"failed">("loading");
 const [message,setMessage]=useState("Checking the payment confirmation…");
 const check=useCallback(async()=>{
  if(!reference){setStatus("failed");setMessage("No payment reference was returned.");return;}
  const {data,error}=await createClient().from("ad_payments").select("status").eq("reference",reference).maybeSingle();
  if(error){setStatus("pending");setMessage("Payment received by checkout. Waiting for the secure confirmation from Paystack.");return;}
  if(data?.status==="success"){setStatus("success");setMessage("Payment confirmed. Your advertising booking is marked as paid.");}
  else if(data?.status==="failed"||data?.status==="reversed"){setStatus("failed");setMessage("The payment was not completed. You can return to your booking and try again.");}
  else {setStatus("pending");setMessage("Payment is awaiting Paystack's secure confirmation. Refresh this page in a moment.");}
 }
 useEffect(()=>{void check()},[reference]);
 return <main className="min-h-screen bg-slate-950 px-4 py-16 text-white"><div className="mx-auto max-w-xl rounded-2xl border border-white/10 bg-slate-900 p-7"><p className="text-xs font-bold uppercase tracking-widest text-amber-300">Gist House · Advertising</p><h1 className="mt-3 text-2xl font-black">Payment status</h1><p role="status" className="mt-4 text-sm text-slate-300">{message}</p>{reference&&<p className="mt-3 break-all text-xs text-slate-500">Reference: {reference}</p>}{status!=="success"&&<button onClick={()=>void check()} className="mt-5 rounded-lg border border-white/20 px-4 py-2 text-sm font-semibold">Refresh status</button>}<Link href="/advertise" className="mt-5 block text-sm font-bold text-amber-200 underline">Return to advertising</Link></div></main>
}
