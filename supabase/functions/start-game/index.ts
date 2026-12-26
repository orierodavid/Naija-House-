import { createClient } from "https://esm.sh/@supabase/supabase-js@2.57.0";
const cors={"Access-Control-Allow-Origin":"*","Access-Control-Allow-Headers":"authorization, apikey, content-type","Content-Type":"application/json"};
Deno.serve(async(req:Request)=>{
 if(req.method==="OPTIONS") return new Response("ok",{headers:cors});
 if(req.method!=="POST") return new Response(JSON.stringify({error:"POST required"}),{status:405,headers:cors});
 const url=Deno.env.get("SUPABASE_URL")!,anon=Deno.env.get("SUPABASE_ANON_KEY")!,service=Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
 const auth=req.headers.get("Authorization"); if(!auth) return new Response(JSON.stringify({error:"Authentication required"}),{status:401,headers:cors});
 const caller=createClient(url,anon,{global:{headers:{Authorization:auth}}});
 const {data:{user},error:ue}=await caller.auth.getUser(); if(ue||!user) return new Response(JSON.stringify({error:"Invalid session"}),{status:401,headers:cors});
 if(!["housemate","admin"].includes(user.app_metadata?.role)) return new Response(JSON.stringify({error:"Housemate access required"}),{status:403,headers:cors});
 const body=await req.json().catch(()=>null); if(!body?.session_id) return new Response(JSON.stringify({error:"session_id required"}),{status:400,headers:cors});
 const db=createClient(url,service);
 const {data:attempt,error}=await db.rpc("stage05_start_attempt",{p_session_id:body.session_id,p_user_id:user.id});
 if(error) return new Response(JSON.stringify({error:error.message,code:error.code}),{status:409,headers:cors});
 const {data:session,error:se}=await db.from("game_sessions").select("id,game_id,session_type,opens_at,closes_at,challenge_payload").eq("id",body.session_id).single();
 if(se) return new Response(JSON.stringify({error:se.message}),{status:500,headers:cors});
 const [{data:game,error:ge},{data:key,error:ke}]=await Promise.all([
  db.from("game_catalog").select("slug,title,engine_key,content_set,public_config").eq("id",session.game_id).single(),
  db.from("game_answer_keys").select("answer_key").eq("game_id",session.game_id).single()
 ]);
 if(ge||ke) return new Response(JSON.stringify({error:"Game challenge is not configured"}),{status:503,headers:cors});
 const challenge=key.answer_key?.public_challenge??game.public_config;
 return new Response(JSON.stringify({attempt_id:attempt.id,session:{id:session.id,type:session.session_type,opens_at:session.opens_at,closes_at:session.closes_at},game,challenge,server_started_at:attempt.started_at,server_deadline:attempt.deadline_at,attempt_status:attempt.status}),{status:200,headers:cors});
});