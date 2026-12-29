import { createClient } from "https://esm.sh/@supabase/supabase-js@2.57.0";
const headers={"Access-Control-Allow-Origin":"*","Access-Control-Allow-Headers":"authorization, apikey, content-type","Content-Type":"application/json"};
Deno.serve(async(req:Request)=>{
 if(req.method==="OPTIONS") return new Response("ok",{headers});
 if(req.method!=="POST") return new Response(JSON.stringify({error:"POST required"}),{status:405,headers});
 const url=Deno.env.get("SUPABASE_URL"),anon=Deno.env.get("SUPABASE_ANON_KEY"),service=Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
 const auth=req.headers.get("Authorization"),secret=Deno.env.get("PAYSTACK_SECRET_KEY");
 if(!url||!anon||!service||!auth) return new Response(JSON.stringify({error:"Authentication required"}),{status:401,headers});
 if(!secret||!secret.startsWith("sk_test_")) return new Response(JSON.stringify({error:"Refunds are test-mode only"}),{status:503,headers});
 const caller=createClient(url,anon,{global:{headers:{Authorization:auth}}});
 const {data:{user},error:ue}=await caller.auth.getUser();
 if(ue||!user||user.app_metadata?.role!=="admin") return new Response(JSON.stringify({error:"Admin only"}),{status:403,headers});
 const body=await req.json().catch(()=>null);
 if(!body?.payment_id||!Number.isInteger(body.amount_kobo)||!Number.isInteger(body.vote_units_to_reverse)||typeof body.reason!=="string"||!body.idempotency_key) return new Response(JSON.stringify({error:"payment_id, amount_kobo, vote_units_to_reverse, reason and idempotency_key are required"}),{status:400,headers});
 const {data:refundId,error:requestError}=await caller.rpc("stage08_create_vote_refund_request",{
  p_payment_id:body.payment_id,p_amount_kobo:body.amount_kobo,p_vote_units_to_reverse:body.vote_units_to_reverse,p_reason:body.reason,p_idempotency_key:body.idempotency_key
 });
 if(requestError||!refundId) return new Response(JSON.stringify({error:requestError?.message??"Could not create refund request"}),{status:409,headers});
 const admin=createClient(url,service);
 const [{data:refund,error:re},{data:payment,error:pe}]=await Promise.all([
  admin.from("stage08_vote_refunds").select("*").eq("id",refundId).single(),
  admin.from("stage08_vote_payments").select("payment_reference").eq("id",body.payment_id).single()
 ]);
 if(re||pe) return new Response(JSON.stringify({error:"Refund record unavailable"}),{status:500,headers});
 if(refund.status==="processed") return new Response(JSON.stringify({status:"processed",refund_id:refundId,refund_reference:refund.provider_refund_id}),{status:200,headers});
 const refundReference=refund.provider_refund_id??"GHVR-"+refund.id.replaceAll("-","");
 if(refund.provider_refund_id) return new Response(JSON.stringify({status:refund.status,refund_id:refundId,refund_reference:refundReference}),{status:200,headers});
 // Persist the deterministic provider reference before calling Paystack to avoid a webhook race.
 const {error:referenceError}=await admin.from("stage08_vote_refunds").update({provider_refund_id:refundReference}).eq("id",refundId).eq("status","requested");
 if(referenceError) return new Response(JSON.stringify({error:"Could not persist refund reference"}),{status:503,headers});
 const response=await fetch("https://api.paystack.co/refund",{method:"POST",headers:{"Authorization":\`Bearer \${secret}\`,"Content-Type":"application/json"},
  body:JSON.stringify({transaction:payment.payment_reference,amount:refund.amount_kobo,currency:"NGN",reference:refundReference,customer_note:refund.reason,merchant_note:"Gist House viewer vote refund"})});
 const result=await response.json().catch(()=>null);
 if(!response.ok||!result?.status){
  await admin.rpc("stage08_mark_vote_refund_failed",{p_refund_id:refundId,p_payload:result??{error:"Paystack refund request failed"}});
  return new Response(JSON.stringify({error:result?.message??"Paystack refund request failed"}),{status:502,headers});
 }
 await admin.from("stage08_vote_refunds").update({provider_payload:result.data??result}).eq("id",refundId).eq("status","requested");
 if(result.data?.status==="processed"){
  const {error}=await admin.rpc("stage08_finalize_vote_refund",{p_refund_id:refundId,p_provider_refund_id:refundReference,p_provider_payload:result.data});
  if(error) return new Response(JSON.stringify({error:"Paystack processed refund but local reconciliation needs retry",refund_id:refundId}),{status:503,headers});
 }
 return new Response(JSON.stringify({status:result.data?.status??"pending",refund_id:refundId,refund_reference:refundReference}),{status:200,headers});
});