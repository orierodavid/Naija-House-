import { createClient } from "https://esm.sh/@supabase/supabase-js@2.57.0";
const headers={"Access-Control-Allow-Origin":"*","Access-Control-Allow-Headers":"authorization, apikey, content-type","Content-Type":"application/json"};
Deno.serve(async(req:Request)=>{
 if(req.method==="OPTIONS") return new Response("ok",{headers});
 if(req.method!=="POST") return new Response(JSON.stringify({error:"POST required"}),{status:405,headers});
 const url=Deno.env.get("SUPABASE_URL"),anon=Deno.env.get("SUPABASE_ANON_KEY"),service=Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
 const auth=req.headers.get("Authorization"),secret=Deno.env.get("PAYSTACK_SECRET_KEY");
 if(!url||!anon||!service||!auth) return new Response(JSON.stringify({error:"Authentication required"}),{status:401,headers});
 if(!secret||!secret.startsWith("sk_test_")) return new Response(JSON.stringify({error:"Refund retry is test-mode only"}),{status:503,headers});
 const caller=createClient(url,anon,{global:{headers:{Authorization:auth}}});
 const {data:{user},error:ue}=await caller.auth.getUser();
 if(ue||!user||user.app_metadata?.role!=="admin") return new Response(JSON.stringify({error:"Admin only"}),{status:403,headers});
 const body=await req.json().catch(()=>null);
 if(!body?.refund_id||typeof body.account_number!=="string"||!/^[0-9]{10}$/.test(body.account_number)||typeof body.bank_id!=="string"||!/^[0-9]{1,10}$/.test(body.bank_id))
  return new Response(JSON.stringify({error:"refund_id, a 10-digit account_number and numeric bank_id are required"}),{status:400,headers});
 const admin=createClient(url,service);
 const {data:refund,error}=await admin.from("stage08_vote_refunds").select("id,status,provider_refund_id").eq("id",body.refund_id).single();
 if(error||!refund) return new Response(JSON.stringify({error:"Refund not found"}),{status:404,headers});
 if(refund.status!=="needs_attention"||!refund.provider_refund_id) return new Response(JSON.stringify({error:"Only a Paystack needs-attention refund can be retried"}),{status:409,headers});
 const get=await fetch("https://api.paystack.co/refund?reference="+encodeURIComponent(refund.provider_refund_id),{headers:{"Authorization":\`Bearer \${secret}\`}});
 const existing=await get.json().catch(()=>null);
 const item=existing?.data?.find((x:any)=>x.reference===refund.provider_refund_id);
 if(!get.ok||!existing?.status||!item||item.status!=="needs-attention")
  return new Response(JSON.stringify({error:"Paystack refund is no longer in needs-attention state; refresh its status before retrying"}),{status:409,headers});
 const response=await fetch("https://api.paystack.co/refund/retry_with_customer_details/"+encodeURIComponent(String(item.id)),{
  method:"POST",headers:{"Authorization":\`Bearer \${secret}\`,"Content-Type":"application/json"},
  body:JSON.stringify({refund_account_details:{currency:"NGN",account_number:body.account_number,bank_id:body.bank_id}})
 });
 const result=await response.json().catch(()=>null);
 if(!response.ok||!result?.status) return new Response(JSON.stringify({error:result?.message??"Paystack refund retry failed"}),{status:502,headers});
 const status=String(result.data?.status??"processing");
 if(status==="processed"){
  const {error}=await admin.rpc("stage08_finalize_vote_refund",{p_refund_id:refund.id,p_provider_refund_id:refund.provider_refund_id,p_provider_payload:{status,id:result.data?.id,reference:refund.provider_refund_id}});
  if(error) return new Response(JSON.stringify({error:"Paystack accepted refund but local reconciliation needs retry"}),{status:503,headers});
 }else if(status==="failed"){
  await admin.rpc("stage08_mark_vote_refund_failed",{p_refund_id:refund.id,p_payload:{status,id:result.data?.id}});
 }else{
  const {error}=await admin.rpc("stage08_update_vote_refund_status",{p_refund_id:refund.id,p_provider_status:status,p_provider_refund_id:refund.provider_refund_id,
   p_provider_payload:{status,id:result.data?.id,expected_at:result.data?.expected_at??null}});
  if(error) return new Response(JSON.stringify({error:"Paystack accepted retry but local status update needs retry"}),{status:503,headers});
 }
 // Account number and bank ID are deliberately not stored or returned.
 return new Response(JSON.stringify({status,refund_id:refund.id}),{status:200,headers});
});