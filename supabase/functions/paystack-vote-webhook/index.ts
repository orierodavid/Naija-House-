import { createClient } from "https://esm.sh/@supabase/supabase-js@2.57.0";
const headers={"Content-Type":"application/json"};
function hex(bytes:Uint8Array){return [...bytes].map(x=>x.toString(16).padStart(2,"0")).join("");}
function equal(a:string,b:string){if(a.length!==b.length)return false;let x=0;for(let i=0;i<a.length;i++)x|=a.charCodeAt(i)^b.charCodeAt(i);return x===0;}
async function sign(secret:string,data:Uint8Array){const key=await crypto.subtle.importKey("raw",new TextEncoder().encode(secret),{name:"HMAC",hash:"SHA-512"},false,["sign"]);return hex(new Uint8Array(await crypto.subtle.sign("HMAC",key,data)));}
async function digest(secret:string,value:string){const key=await crypto.subtle.importKey("raw",new TextEncoder().encode(secret),{name:"HMAC",hash:"SHA-256"},false,["sign"]);return hex(new Uint8Array(await crypto.subtle.sign("HMAC",key,new TextEncoder().encode(value))));}
function parseSignature(value:string){let timestamp:string|null=null;const signatures:string[]=[];for(const part of value.split(",")){const i=part.indexOf("=");if(i<0)continue;const k=part.slice(0,i).trim(),v=part.slice(i+1).trim();if(k==="t")timestamp=v;if(k==="v1"){const j=v.indexOf(":");if(j>=0)signatures.push(v.slice(j+1));}}return {timestamp,signatures};}
Deno.serve(async(req:Request)=>{
 if(req.method!=="POST") return new Response("POST required",{status:405,headers});
 const url=Deno.env.get("SUPABASE_URL"),service=Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
 const secret=Deno.env.get("PAYSTACK_SECRET_KEY"),webhookSecret=Deno.env.get("PAYSTACK_WEBHOOK_SECRET");
 if(!url||!service||!secret||!secret.startsWith("sk_test_")||!webhookSecret?.startsWith("whsec_")) return new Response("Webhook configuration unavailable",{status:503,headers});
 const raw=new Uint8Array(await req.arrayBuffer());const signature=req.headers.get("Paystack-Signature")??"";
 const parsed=parseSignature(signature);const ts=Number(parsed.timestamp);
 const source=req.headers.get("cf-connecting-ip")??req.headers.get("x-forwarded-for")??"unknown";
 const sourceHash=await digest(webhookSecret,source);
 let valid=false;
 if(parsed.timestamp&&Number.isFinite(ts)&&Math.abs(Math.floor(Date.now()/1000)-ts)<=300){
  const prefix=new TextEncoder().encode(parsed.timestamp+".");const message=new Uint8Array(prefix.length+raw.length);message.set(prefix);message.set(raw,prefix.length);
  const expected=await sign(webhookSecret,message);valid=parsed.signatures.some(s=>equal(s.toLowerCase(),expected));
 }
 const db=createClient(url,service);
 if(!valid){
  await db.rpc("stage08_record_webhook_security_event",{p_event_type:"signature_failed",p_source_hash:sourceHash,p_reference:null});
  return new Response("Invalid signature",{status:401,headers});
 }
 let event:any;try{event=JSON.parse(new TextDecoder().decode(raw));}catch{return new Response("Invalid JSON",{status:400,headers});}
 const data=event?.data??{};
 if(event.event==="charge.success"){
  const reference=String(data.reference??"");
  const verify=await fetch("https://api.paystack.co/transaction/verify/"+encodeURIComponent(reference),{headers:{"Authorization":\`Bearer \${secret}\`}});
  const result=await verify.json().catch(()=>null);
  if(!verify.ok||!result?.status||result?.data?.status!=="success"){
   await db.rpc("stage08_record_webhook_security_event",{p_event_type:"verification_failed",p_source_hash:sourceHash,p_reference:reference});
   return new Response("Payment verification failed",{status:409,headers});
  }
  const tx=result.data;
  if(tx.reference!==reference||tx.currency!=="NGN"||!Number.isInteger(tx.amount)){
   await db.rpc("stage08_record_webhook_security_event",{p_event_type:"amount_mismatch",p_source_hash:sourceHash,p_reference:reference});
   return new Response("Payment verification mismatch",{status:409,headers});
  }
  const {error}=await db.rpc("stage08_credit_vote_payment",{
   p_reference:reference,p_transaction_id:String(tx.id),p_amount_kobo:tx.amount,p_currency:tx.currency,
   p_provider_event_key:"charge.success:"+reference+":"+String(tx.id),p_payload:{event:"charge.success",verified:true,transaction_id:tx.id}
  });
  if(error) return new Response("Payment credit failed",{status:409,headers});
 } else if(event.event==="charge.failed"){
  const reference=String(data.reference??"");
  await db.rpc("stage08_mark_vote_payment_failed",{p_reference:reference,p_event_key:"charge.failed:"+reference+":"+String(data.id??"unknown"),p_payload:data});
 } else if(event.event==="refund.processed"){
  const transactionReference=String(data.transaction_reference??data.transaction?.reference??"");
  const refundReference=String(data.refund_reference??data.reference??"");
  const {data:payment}=await db.from("stage08_vote_payments").select("id").eq("payment_reference",transactionReference).maybeSingle();
  if(payment){
   const {data:refund}=await db.from("stage08_vote_refunds").select("id").eq("payment_id",payment.id).eq("provider_refund_id",refundReference).maybeSingle();
   if(refund){
    const {error}=await db.rpc("stage08_finalize_vote_refund",{p_refund_id:refund.id,p_provider_refund_id:refundReference,p_provider_payload:data});
    if(error) return new Response("Refund processing failed",{status:409,headers});
   }
  }
 } else if(event.event==="refund.failed"){
  const transactionReference=String(data.transaction_reference??"");
  const refundReference=String(data.refund_reference??data.reference??"");
  const {data:payment}=await db.from("stage08_vote_payments").select("id").eq("payment_reference",transactionReference).maybeSingle();
  if(payment){
   const {data:refund}=await db.from("stage08_vote_refunds").select("id").eq("payment_id",payment.id).eq("provider_refund_id",refundReference).maybeSingle();
   if(refund) await db.rpc("stage08_mark_vote_refund_failed",{p_refund_id:refund.id,p_payload:data});
  }
 }
 return new Response(JSON.stringify({received:true}),{status:200,headers});
});