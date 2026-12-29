import { createClient } from "https://esm.sh/@supabase/supabase-js@2.57.0";
const headers={"Content-Type":"application/json"};
declare const EdgeRuntime:{waitUntil:(promise:Promise<unknown>)=>void};
function hex(bytes:Uint8Array){return [...bytes].map(x=>x.toString(16).padStart(2,"0")).join("");}
function equal(a:string,b:string){if(!/^[0-9a-f]{128}$/.test(a)||!/^[0-9a-f]{128}$/.test(b))return false;let x=0;for(let i=0;i<128;i++)x|=a.charCodeAt(i)^b.charCodeAt(i);return x===0;}
async function sign(secret:string,data:Uint8Array){const key=await crypto.subtle.importKey("raw",new TextEncoder().encode(secret),{name:"HMAC",hash:"SHA-512"},false,["sign"]);return hex(new Uint8Array(await crypto.subtle.sign("HMAC",key,data)));}
async function digest(secret:string,value:string){const key=await crypto.subtle.importKey("raw",new TextEncoder().encode(secret),{name:"HMAC",hash:"SHA-256"},false,["sign"]);return hex(new Uint8Array(await crypto.subtle.sign("HMAC",key,new TextEncoder().encode(value))));}
function parseSignature(value:string){let timestamp:string|null=null;const signatures:string[]=[];for(const part of value.split(",")){const i=part.indexOf("=");if(i<0)continue;const k=part.slice(0,i).trim(),v=part.slice(i+1).trim();if(k==="t"){if(timestamp!==null||!/^[0-9]+$/.test(v))return null;timestamp=v;}else if(k==="v1"){const j=v.indexOf(":");if(j>0){const sig=v.slice(j+1);if(/^[0-9a-f]{128}$/.test(sig))signatures.push(sig);}}}return timestamp&&signatures.length?{timestamp,signatures}:null;}
async function processEvent(db:ReturnType<typeof createClient>,inboxId:string,event:any,secret:string,sourceHash:string){
 const data=event?.data??{};await db.from("stage08_paystack_webhook_inbox").update({status:"processing",attempt_count:1,last_error:null}).eq("id",inboxId);
 try{
  if(event.event==="charge.success"){
   const reference=String(data.reference??"");
   const verify=await fetch("https://api.paystack.co/transaction/verify/"+encodeURIComponent(reference),{headers:{"Authorization":\`Bearer \${secret}\`}});
   const result=await verify.json().catch(()=>null);
   if(!verify.ok||!result?.status||result?.data?.status!=="success"){
    await db.rpc("stage08_record_webhook_security_event",{p_event_type:"verification_failed",p_source_hash:sourceHash,p_reference:reference});
    throw new Error("Paystack transaction verification failed");
   }
   const tx=result.data;
   if(tx.reference!==reference||tx.currency!=="NGN"||!Number.isInteger(tx.amount)) {
    await db.rpc("stage08_record_webhook_security_event",{p_event_type:"amount_mismatch",p_source_hash:sourceHash,p_reference:reference});
    throw new Error("Verified payment reference, amount or currency mismatch");
   }
   const {error}=await db.rpc("stage08_credit_vote_payment",{
    p_reference:reference,p_transaction_id:String(tx.id),p_amount_kobo:tx.amount,p_currency:tx.currency,
    p_provider_event_key:"charge.success:"+reference+":"+String(tx.id),p_payload:{event:"charge.success",verified:true,transaction_id:tx.id}
   });
   if(error) throw new Error(error.message);
  }else if(event.event==="charge.failed"){
   const reference=String(data.reference??"");
   const {error}=await db.rpc("stage08_mark_vote_payment_failed",{p_reference:reference,p_event_key:"charge.failed:"+reference+":"+String(data.id??"unknown"),p_payload:data});
   if(error) throw new Error(error.message);
  }else if(event.event==="refund.processed"){
   const transactionReference=String(data.transaction_reference??data.transaction?.reference??"");
   const refundReference=String(data.refund_reference??data.reference??"");
   const {data:payment,error:pe}=await db.from("stage08_vote_payments").select("id").eq("payment_reference",transactionReference).maybeSingle();
   if(pe) throw new Error(pe.message);
   if(payment){
    const {data:refund,error:re}=await db.from("stage08_vote_refunds").select("id").eq("payment_id",payment.id).eq("provider_refund_id",refundReference).maybeSingle();
    if(re) throw new Error(re.message);
    if(refund){
     const {error}=await db.rpc("stage08_finalize_vote_refund",{p_refund_id:refund.id,p_provider_refund_id:refundReference,p_provider_payload:data});
     if(error) throw new Error(error.message);
    }
   }
  }else if(event.event==="refund.failed"){
   const transactionReference=String(data.transaction_reference??"");
   const refundReference=String(data.refund_reference??data.reference??"");
   const {data:payment}=await db.from("stage08_vote_payments").select("id").eq("payment_reference",transactionReference).maybeSingle();
   if(payment){
    const {data:refund}=await db.from("stage08_vote_refunds").select("id").eq("payment_id",payment.id).eq("provider_refund_id",refundReference).maybeSingle();
    if(refund){const {error}=await db.rpc("stage08_mark_vote_refund_failed",{p_refund_id:refund.id,p_payload:data});if(error)throw new Error(error.message);}
   }
  }
  await db.from("stage08_paystack_webhook_inbox").update({status:"processed",processed_at:new Date().toISOString(),last_error:null}).eq("id",inboxId);
 }catch(e){
  await db.from("stage08_paystack_webhook_inbox").update({status:"failed",last_error:String(e).slice(0,1000)}).eq("id",inboxId);
 }
}
Deno.serve(async(req:Request)=>{
 if(req.method!=="POST") return new Response("POST required",{status:405,headers});
 const url=Deno.env.get("SUPABASE_URL"),service=Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
 const secret=Deno.env.get("PAYSTACK_SECRET_KEY"),webhookSecret=Deno.env.get("PAYSTACK_WEBHOOK_SECRET");
 if(!url||!service||!secret||!secret.startsWith("sk_test_")||!webhookSecret?.startsWith("whsec_")) return new Response("Webhook configuration unavailable",{status:503,headers});
 const raw=new Uint8Array(await req.arrayBuffer());const parsed=parseSignature(req.headers.get("Paystack-Signature")??"");
 const source=req.headers.get("cf-connecting-ip")??req.headers.get("x-forwarded-for")??"unknown";
 const sourceHash=await digest(webhookSecret,source);
 let valid=false;
 if(parsed){const ts=Number(parsed.timestamp);if(Number.isFinite(ts)&&Math.abs(Math.floor(Date.now()/1000)-ts)<=300){
  const prefix=new TextEncoder().encode(parsed.timestamp+".");const message=new Uint8Array(prefix.length+raw.length);message.set(prefix);message.set(raw,prefix.length);
  const expected=await sign(webhookSecret,message);valid=parsed.signatures.some(s=>equal(s,expected));
 }}
 const db=createClient(url,service);
 if(!valid){await db.rpc("stage08_record_webhook_security_event",{p_event_type:"signature_failed",p_source_hash:sourceHash,p_reference:null});return new Response("Invalid signature",{status:401,headers});}
 let event:any;try{event=JSON.parse(new TextDecoder().decode(raw));}catch{return new Response("Invalid JSON",{status:400,headers});}
 const data=event?.data??{};
 const reference=String(data.reference??data.transaction_reference??"");
 const eventKey=event.event==="charge.success"||event.event==="charge.failed"
  ?event.event+":"+reference+":"+String(data.id??"unknown")
  :event.event==="refund.processed"||event.event==="refund.failed"
   ?event.event+":"+String(data.refund_reference??data.reference??data.id??"unknown")
   :"other:"+await digest(webhookSecret,new TextDecoder().decode(raw));
 const {data:inserted,error:insertError}=await db.from("stage08_paystack_webhook_inbox").upsert({
  event_key:eventKey,event_type:String(event.event??"unknown"),payment_reference:reference||null,payload:event,status:"pending"
 },{onConflict:"event_key",ignoreDuplicates:true}).select("id,status").maybeSingle();
 if(insertError) return new Response("Could not persist webhook event",{status:503,headers});
 let inbox=inserted;
 if(!inbox){const {data:existing,error}=await db.from("stage08_paystack_webhook_inbox").select("id,status").eq("event_key",eventKey).single();if(error||!existing)return new Response("Webhook event unavailable",{status:503,headers});inbox=existing;}
 if(inbox.status==="processed") return new Response(JSON.stringify({received:true,replayed:true}),{status:200,headers});
 await db.from("stage08_paystack_webhook_inbox").update({status:"pending",attempt_count:1,last_error:null}).eq("id",inbox.id).neq("status","processed");
 const task=processEvent(db,inbox.id,event,secret,sourceHash);
 if(typeof EdgeRuntime!=="undefined") EdgeRuntime.waitUntil(task); else await task;
 return new Response(JSON.stringify({received:true}),{status:200,headers});
});