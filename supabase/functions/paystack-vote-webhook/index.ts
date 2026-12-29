import { createClient } from "https://esm.sh/@supabase/supabase-js@2.57.0";
import { verifyPaystackSignature } from "../_shared/paystack-signature.ts";
const headers={"Content-Type":"application/json"};
async function digest(secret:string,value:string){const key=await crypto.subtle.importKey("raw",new TextEncoder().encode(secret),{name:"HMAC",hash:"SHA-256"},false,["sign"]);return [...new Uint8Array(await crypto.subtle.sign("HMAC",key,new TextEncoder().encode(value)))].map(x=>x.toString(16).padStart(2,"0")).join("");}
function safeProviderPayload(event:any){
 const d=event?.data??{},safe:Record<string,unknown>={};
 for(const k of ["id","reference","transaction_reference","refund_reference","amount","currency","status","paid_at","transaction_date","gateway_response","channel","domain","requested_amount","created_at","updated_at","failure_reason","message"]){
  if(d[k]!==undefined&&d[k]!==null)safe[k]=d[k];
 }
 return {event:String(event?.event??"unknown"),data:safe};
}
async function findRefund(db:ReturnType<typeof createClient>,data:any){
 const transactionReference=String(data.transaction_reference??data.transaction?.reference??"");
 if(!transactionReference) throw new Error("Refund webhook is missing transaction_reference");
 const {data:payment,error:pe}=await db.from("stage08_vote_payments").select("id").eq("payment_reference",transactionReference).maybeSingle();
 if(pe) throw new Error(pe.message);
 if(!payment) throw new Error("Refund webhook payment reference is unknown");
 const refundReference=String(data.refund_reference??"");
 if(refundReference){
  const {data:refund,error}=await db.from("stage08_vote_refunds").select("id,provider_refund_id,status,amount_kobo").eq("payment_id",payment.id).eq("provider_refund_id",refundReference).maybeSingle();
  if(error) throw new Error(error.message);
  if(!refund) throw new Error("Paystack refund reference does not match a Gist House refund");
  return refund;
 }
 const alternateReference=String(data.reference??"");
 if(alternateReference){
  const {data:refund,error}=await db.from("stage08_vote_refunds").select("id,provider_refund_id,status,amount_kobo").eq("payment_id",payment.id).eq("provider_refund_id",alternateReference).maybeSingle();
  if(error) throw new Error(error.message);
  if(refund) return refund;
 }
 const amount=Number(data.amount);
 let query=db.from("stage08_vote_refunds").select("id,provider_refund_id,status,amount_kobo")
  .eq("payment_id",payment.id).in("status",["requested","processing","needs_attention","failed","processed"]);
 if(Number.isFinite(amount)&&amount>0) query=query.eq("amount_kobo",amount);
 const {data:refunds,error}=await query.order("created_at",{ascending:false});
 if(error) throw new Error(error.message);
 const matches=refunds??[];
 if(matches.length!==1) throw new Error("Could not uniquely match Paystack refund webhook to a Gist House refund");
 return matches[0];
}
async function processEvent(db:ReturnType<typeof createClient>,inboxId:string,event:any,secret:string,sourceHash:string):Promise<boolean>{
 const data=event?.data??{};
 await db.from("stage08_paystack_webhook_inbox").update({status:"processing",last_error:null}).eq("id",inboxId).neq("status","processed");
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
   if(tx.reference!==reference||tx.currency!=="NGN"||!Number.isInteger(tx.amount)){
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
   const {error}=await db.rpc("stage08_mark_vote_payment_failed",{p_reference:reference,p_event_key:"charge.failed:"+reference+":"+String(data.id??"unknown"),p_payload:safeProviderPayload(event)});
   if(error) throw new Error(error.message);
  }else if(["refund.pending","refund.processing","refund.needs-attention"].includes(event.event)){
   const refund=await findRefund(db,data);
   const {error}=await db.rpc("stage08_update_vote_refund_status",{
    p_refund_id:refund.id,p_provider_status:event.event.replace("refund.",""),
    p_provider_refund_id:String(data.refund_reference??refund.provider_refund_id??"")||null,p_provider_payload:safeProviderPayload(event)
   });
   if(error) throw new Error(error.message);
  }else if(event.event==="refund.processed"){
   const refund=await findRefund(db,data);
   const {error}=await db.rpc("stage08_finalize_vote_refund",{
    p_refund_id:refund.id,p_provider_refund_id:String(data.refund_reference??refund.provider_refund_id??"")||null,p_provider_payload:data
   });
   if(error) throw new Error(error.message);
  }else if(event.event==="refund.failed"){
   const refund=await findRefund(db,data);
   const {error}=await db.rpc("stage08_mark_vote_refund_failed",{p_refund_id:refund.id,p_payload:data});
   if(error) throw new Error(error.message);
  }
  await db.from("stage08_paystack_webhook_inbox").update({status:"processed",processed_at:new Date().toISOString(),last_error:null}).eq("id",inboxId);
  return true;
 }catch(e){
  await db.from("stage08_paystack_webhook_inbox").update({status:"failed",last_error:String(e).slice(0,1000)}).eq("id",inboxId).neq("status","processed");
  return false;
 }
}
Deno.serve(async(req:Request)=>{
 if(req.method!=="POST") return new Response("POST required",{status:405,headers});
 const url=Deno.env.get("SUPABASE_URL"),service=Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
 const secret=Deno.env.get("PAYSTACK_SECRET_KEY"),webhookSecret=Deno.env.get("PAYSTACK_WEBHOOK_SECRET");
 if(!url||!service||!secret||!secret.startsWith("sk_test_")||!webhookSecret?.startsWith("whsec_")) return new Response("Webhook configuration unavailable",{status:503,headers});
 const raw=new Uint8Array(await req.arrayBuffer());
 const source=req.headers.get("cf-connecting-ip")??req.headers.get("x-forwarded-for")??"unknown";
 const sourceHash=await digest(webhookSecret,source);
 const valid=await verifyPaystackSignature(raw,req.headers.get("Paystack-Signature"),webhookSecret);
 const db=createClient(url,service);
 if(!valid){await db.rpc("stage08_record_webhook_security_event",{p_event_type:"signature_failed",p_source_hash:sourceHash,p_reference:null});return new Response("Invalid signature",{status:401,headers});}
 let event:any;try{event=JSON.parse(new TextDecoder().decode(raw));}catch{return new Response("Invalid JSON",{status:400,headers});}
 const data=event?.data??{};
 const reference=String(data.reference??data.transaction_reference??"");
 const refundEvent=String(event.event??"").startsWith("refund.");
 const refundRef=String(data.refund_reference??"");
 const eventKey=event.event==="charge.success"||event.event==="charge.failed"
  ?event.event+":"+reference+":"+String(data.id??"unknown")
  :refundEvent
   ?event.event+":"+(refundRef||await digest(webhookSecret,new TextDecoder().decode(raw)))
   :"other:"+await digest(webhookSecret,new TextDecoder().decode(raw));
 const {data:inserted,error:insertError}=await db.from("stage08_paystack_webhook_inbox").upsert({
  event_key:eventKey,event_type:String(event.event??"unknown"),payment_reference:reference||null,payload:safeProviderPayload(event),status:"pending"
 },{onConflict:"event_key",ignoreDuplicates:true}).select("id,status").maybeSingle();
 if(insertError)return new Response("Could not persist webhook event",{status:503,headers});
 let inbox=inserted;
 if(!inbox){const {data:existing,error}=await db.from("stage08_paystack_webhook_inbox").select("id,status").eq("event_key",eventKey).single();if(error||!existing)return new Response("Webhook event unavailable",{status:503,headers});inbox=existing;}
 if(inbox.status==="processed")return new Response(JSON.stringify({received:true,replayed:true}),{status:200,headers});
 await db.from("stage08_paystack_webhook_inbox").update({status:"pending",last_error:null}).eq("id",inbox.id).neq("status","processed");
 const processed=await processEvent(db,inbox.id,event,secret,sourceHash);
 if(!processed)return new Response(JSON.stringify({received:true,retry:true}),{status:503,headers});
 return new Response(JSON.stringify({received:true}),{status:200,headers});
});