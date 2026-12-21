import { createClient } from "https://esm.sh/@supabase/supabase-js@2.57.0";
const cors={"Access-Control-Allow-Origin":"*","Access-Control-Allow-Headers":"authorization, apikey, content-type","Content-Type":"application/json"};
Deno.serve(async(req:Request)=>{
 if(req.method==="OPTIONS") return new Response("ok",{headers:cors});
 if(req.method!=="POST") return new Response(JSON.stringify({error:"POST required"}),{status:405,headers:cors});
 const url=Deno.env.get("SUPABASE_URL")!,anon=Deno.env.get("SUPABASE_ANON_KEY")!;
 const auth=req.headers.get("Authorization"); if(!auth) return new Response(JSON.stringify({error:"Authentication required"}),{status:401,headers:cors});
 const db=createClient(url,anon,{global:{headers:{Authorization:auth}}});
 const {data:{user},error:ue}=await db.auth.getUser(); if(ue||!user||user.app_metadata?.role!=="admin") return new Response(JSON.stringify({error:"Admin only"}),{status:403,headers:cors});
 const body=await req.json().catch(()=>null); if(!body?.assignment_id||!body?.result) return new Response(JSON.stringify({error:"assignment_id and result required"}),{status:400,headers:cors});
 const {error}=await db.rpc("stage05_review_task",{p_assignment_id:body.assignment_id,p_result:body.result,p_note:body.note??null,p_reason:body.reason??null});
 if(error) return new Response(JSON.stringify({error:error.message,code:error.code}),{status:409,headers:cors});
 return new Response(JSON.stringify({status:"reviewed"}),{status:200,headers:cors});
});