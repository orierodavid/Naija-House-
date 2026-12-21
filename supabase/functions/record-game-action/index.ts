import { createClient } from "https://esm.sh/@supabase/supabase-js@2.57.0";
const cors={"Access-Control-Allow-Origin":"*","Access-Control-Allow-Headers":"authorization, apikey, content-type","Content-Type":"application/json"};
Deno.serve(async(req:Request)=>{
 if(req.method==="OPTIONS") return new Response("ok",{headers:cors});
 if(req.method!=="POST") return new Response(JSON.stringify({error:"POST required"}),{status:405,headers:cors});
 const url=Deno.env.get("SUPABASE_URL")!,anon=Deno.env.get("SUPABASE_ANON_KEY")!,service=Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
 const auth=req.headers.get("Authorization"); if(!auth) return new Response(JSON.stringify({error:"Authentication required"}),{status:401,headers:cors});
 const caller=createClient(url,anon,{global:{headers:{Authorization:auth}}});
 const {data:{user},error:ue}=await caller.auth.getUser(); if(ue||!user) return new Response(JSON.stringify({error:"Invalid session"}),{status:401,headers:cors});
 const body=await req.json().catch(()=>null); if(!body?.attempt_id||typeof body.client_action_id!=="string"||!/^([0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12})$/i.test(body.client_action_id)) return new Response(JSON.stringify({error:"attempt_id and a valid client_action_id are required"}),{status:400,headers:cors});
 const db=createClient(url,service);
 const {data,error}=await db.rpc("stage05_record_game_action",{p_attempt_id:body.attempt_id,p_user_id:user.id,p_client_action_id:body.client_action_id});
 if(error) return new Response(JSON.stringify({error:error.message,code:error.code}),{status:409,headers:cors});
 return new Response(JSON.stringify({signal_index:data.signal_index,latency_ms:data.latency_ms,received_at:data.received_at}),{status:200,headers:cors});
});