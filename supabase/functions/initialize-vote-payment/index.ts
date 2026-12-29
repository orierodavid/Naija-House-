import { createClient } from "https://esm.sh/@supabase/supabase-js@2.57.0";
const headers={"Access-Control-Allow-Origin":"*","Access-Control-Allow-Headers":"authorization, apikey, content-type","Content-Type":"application/json"};
Deno.serve(async(req:Request)=>{
 if(req.method==="OPTIONS") return new Response("ok",{headers});
 if(req.method!=="POST") return new Response(JSON.stringify({error:"POST required"}),{status:405,headers});
 const url=Deno.env.get("SUPABASE_URL"),anon=Deno.env.get("SUPABASE_ANON_KEY"),service=Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
 const auth=req.headers.get("Authorization"),secret=Deno.env.get("PAYSTACK_SECRET_KEY");
 if(!url||!anon||!service||!auth) return new Response(JSON.stringify({error:"Server configuration or authentication missing"}),{status:500,headers});
 if(!secret||!secret.startsWith("sk_test_")) return new Response(JSON.stringify({error:"Vote payments are test-mode only; configure a Paystack sk_test_ key"}),{status:503,headers});
 const caller=createClient(url,anon,{global:{headers:{Authorization:auth}}});
 const {data:{user},error:ue}=await caller.auth.getUser();
 if(ue||!user||user.app_metadata?.role!=="viewer"||!user.email) return new Response(JSON.stringify({error:"Verified viewer with an email account required"}),{status:403,headers});
 const body=await req.json().catch(()=>null);
 if(!body?.round_id||!body?.pack_id||!body?.idempotency_key) return new Response(JSON.stringify({error:"round_id, pack_id and idempotency_key are required"}),{status:400,headers});
 const admin=createClient(url,service);
 const ref="GHV-"+crypto.randomUUID().replaceAll("-","").slice(0,24);
 const {data:payment,error}=await admin.rpc("stage08_create_vote_payment",{
  p_user_id:user.id,p_round_id:body.round_id,p_pack_id:body.pack_id,p_idempotency_key:body.idempotency_key,p_reference:ref
 });
 if(error||!payment) return new Response(JSON.stringify({error:error?.message??"Could not create payment"}),{status:409,headers});
 if(payment.status==="paid") return new Response(JSON.stringify({status:"paid",payment_reference:payment.payment_reference}),{status:200,headers});
 if(payment.authorization_url) return new Response(JSON.stringify({status:payment.status,authorization_url:payment.authorization_url,payment_reference:payment.payment_reference}),{status:200,headers});
 const {data:claim,error:claimError}=await admin.rpc("stage08_claim_vote_payment_initialization",{p_payment_id:payment.id});
 if(claimError||!claim) return new Response(JSON.stringify({error:claimError?.message??"Could not claim payment initialization"}),{status:503,headers});
 if(!claim.claimed){
  if(claim.authorization_url) return new Response(JSON.stringify({status:claim.status,authorization_url:claim.authorization_url,payment_reference:payment.payment_reference}),{status:200,headers});
  if(claim.status==="paid") return new Response(JSON.stringify({status:"paid",payment_reference:payment.payment_reference}),{status:200,headers});
  return new Response(JSON.stringify({status:claim.status??"initializing",payment_reference:payment.payment_reference,message:"Checkout initialization is already in progress. Retry with the same idempotency key shortly."}),{status:202,headers});
 }
 const callback=Deno.env.get("PAYSTACK_VOTE_CALLBACK_URL");
 const payload:Record<string,unknown>={email:user.email,amount:Number(payment.amount_kobo),currency:"NGN",reference:payment.payment_reference,
  channels:Number(payment.amount_kobo)<10000?["card","bank","ussd","qr","payattitude"]:["card","bank","bank_transfer","ussd","qr","payattitude"],
  metadata:{payment_id:payment.id,round_id:payment.round_id,user_id:user.id}};
 if(callback) payload.callback_url=callback;
 const response=await fetch("https://api.paystack.co/transaction/initialize",{method:"POST",headers:{"Authorization":\`Bearer \${secret}\`,"Content-Type":"application/json"},body:JSON.stringify(payload)});
 const result=await response.json().catch(()=>null);
 if(!response.ok||!result?.status||!result?.data?.authorization_url||result.data.reference!==payment.payment_reference){
  await admin.rpc("stage08_release_vote_payment_initialization",{p_payment_id:payment.id});
  return new Response(JSON.stringify({error:result?.message??"Paystack initialization failed"}),{status:502,headers});
 }
 const {error:saveError}=await admin.rpc("stage08_set_vote_payment_authorization",{p_payment_id:payment.id,p_authorization_url:result.data.authorization_url});
 if(saveError) return new Response(JSON.stringify({error:"Checkout was initialized but could not be persisted; retry with the same idempotency key"}),{status:503,headers});
 return new Response(JSON.stringify({status:"pending",authorization_url:result.data.authorization_url,payment_reference:payment.payment_reference}),{status:200,headers});
});