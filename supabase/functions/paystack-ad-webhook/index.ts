import { createClient } from "npm:@supabase/supabase-js@2";
const hex = (bytes: Uint8Array) => Array.from(bytes, b => b.toString(16).padStart(2, "0")).join("");
const equal = (a: string, b: string) => { if (a.length !== b.length) return false; let diff=0; for(let i=0;i<a.length;i++) diff |= a.charCodeAt(i)^b.charCodeAt(i); return diff===0; };
async function validSignature(raw:string, header:string, secret:string) {
  const parts=Object.fromEntries(header.split(",").map(part=>{const i=part.indexOf("=");return [part.slice(0,i).trim(),part.slice(i+1).trim()]}));
  const timestamp=Number(parts.t); if(!Number.isFinite(timestamp)||Math.abs(Date.now()/1000-timestamp)>300)return false;
  const key=await crypto.subtle.importKey("raw",new TextEncoder().encode(secret),{name:"HMAC",hash:"SHA-512"},false,["sign"]);
  const digest=hex(new Uint8Array(await crypto.subtle.sign("HMAC",key,new TextEncoder().encode(`${parts.t}.${raw}`))));
  return header.split(",").filter(x=>x.trim().startsWith("v1=")).some(x=>equal(digest,x.trim().slice(3).split(":").at(-1)??""));
}
Deno.serve(async req=>{
  if(req.method!=="POST")return new Response("Method not allowed",{status:405});
  const hookSecret=Deno.env.get("PAYSTACK_WEBHOOK_SECRET"), paystackSecret=Deno.env.get("PAYSTACK_SECRET_KEY");
  if(!hookSecret||!paystackSecret)return new Response("Webhook not configured",{status:503});
  const raw=await req.text(), signature=req.headers.get("Paystack-Signature")??req.headers.get("x-paystack-signature")??"";
  if(!signature||!(await validSignature(raw,signature,hookSecret)))return new Response("Invalid signature",{status:401});
  let event:any;try{event=JSON.parse(raw)}catch{return new Response("Invalid JSON",{status:400})}
  if(event.event!=="charge.success"||!event.data?.reference)return new Response("Ignored",{status:200});
  const verify=await fetch(`https://api.paystack.co/transaction/verify/${encodeURIComponent(event.data.reference)}`,{headers:{Authorization:`Bearer ${paystackSecret}`}});
  const verified=await verify.json().catch(()=>null);
  if(!verify.ok||!verified?.status||verified.data?.status!=="success")return new Response("Verification failed",{status:400});
  const admin=createClient(Deno.env.get("SUPABASE_URL")!,Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
  const reference=String(verified.data.reference);
  const {data:payment}=await admin.from("ad_payments").select("id,booking_id,amount_kobo,currency,status").eq("reference",reference).single();
  if(!payment)return new Response("Unknown reference",{status:404});
  if(payment.status==="success")return new Response("Already processed",{status:200});
  if(Number(verified.data.amount)!==Number(payment.amount_kobo)||verified.data.currency!==payment.currency)return new Response("Amount mismatch",{status:400});
  const {error:e1}=await admin.from("ad_payments").update({status:"success",provider_transaction_id:String(verified.data.id),paid_at:new Date().toISOString(),provider_payload:{event:"charge.success",channel:verified.data.channel}}).eq("id",payment.id).neq("status","success");
  if(e1)return new Response("Could not record payment",{status:500});
  const {error:e2}=await admin.from("ad_bookings").update({payment_status:"paid"}).eq("id",payment.booking_id).eq("payment_reference",reference);
  if(e2)return new Response("Could not update booking",{status:500});
  return new Response("OK",{status:200});
});