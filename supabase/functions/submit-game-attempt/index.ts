import { createClient } from "https://esm.sh/@supabase/supabase-js@2.57.0";
const cors={"Access-Control-Allow-Origin":"*","Access-Control-Allow-Headers":"authorization, apikey, content-type","Content-Type":"application/json"};
function stable(v:unknown):string { if(Array.isArray(v)) return "["+v.map(stable).join(",")+"]"; if(v&&typeof v==="object") return "{"+Object.keys(v as object).sort().map(k=>JSON.stringify(k)+":"+stable((v as Record<string,unknown>)[k])).join(",")+"}"; return JSON.stringify(v) ?? "undefined"; }
Deno.serve(async(req:Request)=>{
 if(req.method==="OPTIONS") return new Response("ok",{headers:cors});
 if(req.method!=="POST") return new Response(JSON.stringify({error:"POST required"}),{status:405,headers:cors});
 const url=Deno.env.get("SUPABASE_URL")!,anon=Deno.env.get("SUPABASE_ANON_KEY")!,service=Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
 const auth=req.headers.get("Authorization"); if(!auth) return new Response(JSON.stringify({error:"Authentication required"}),{status:401,headers:cors});
 const caller=createClient(url,anon,{global:{headers:{Authorization:auth}}});
 const {data:{user},error:ue}=await caller.auth.getUser(); if(ue||!user) return new Response(JSON.stringify({error:"Invalid session"}),{status:401,headers:cors});
 const body=await req.json().catch(()=>null); if(!body?.attempt_id||!body?.answers||typeof body.answers!=="object"||Array.isArray(body.answers)) return new Response(JSON.stringify({error:"attempt_id and answers object required"}),{status:400,headers:cors});
 const db=createClient(url,service);
 const {data:attempt,error:ae}=await db.from("game_attempts").select("id,user_id,session_id,started_at,deadline_at,status").eq("id",body.attempt_id).single();
 if(ae||attempt.user_id!==user.id) return new Response(JSON.stringify({error:"Attempt not found"}),{status:404,headers:cors});
 const {data:session,error:se}=await db.from("game_sessions").select("game_id").eq("id",attempt.session_id).single(); if(se) return new Response(JSON.stringify({error:se.message}),{status:500,headers:cors});
 const [{data:key,error:ke},{data:game,error:ge}]=await Promise.all([db.from("game_answer_keys").select("answer_key").eq("game_id",session.game_id).single(),db.from("game_catalog").select("engine_key").eq("id",session.game_id).single()]); if(ke||ge) return new Response(JSON.stringify({error:"Scoring key unavailable"}),{status:503,headers:cors});
 const expected=key.answer_key?.answers; if(!expected||typeof expected!=="object"||Array.isArray(expected)) return new Response(JSON.stringify({error:"Game scoring key is invalid"}),{status:503,headers:cors});
 const points=Number.isInteger(key.answer_key?.points_per_correct)?key.answer_key.points_per_correct:10;
 let score=0;
 if(game.engine_key==="speed-tap"){
  const targets=Array.isArray((expected as Record<string,unknown>).taps)?(expected as Record<string,unknown>).taps as number[]:[];
  const {data:actions,error:actionError}=await db.from("game_actions").select("signal_index,latency_ms").eq("attempt_id",attempt.id);
  if(actionError) return new Response(JSON.stringify({error:"Timed actions unavailable"}),{status:503,headers:cors});
  for(const action of actions??[]){
   if(targets.includes(action.signal_index)&&action.latency_ms<=1500) score+=points;
   else if(!targets.includes(action.signal_index)) score-=5;
  }
  score=Math.max(0,score);
 } else {
  for(const [k,v] of Object.entries(expected as Record<string,unknown>)){ if(stable((body.answers as Record<string,unknown>)[k])===stable(v)) score+=points; }
 }
 const elapsed=Math.max(0,Date.now()-Date.parse(attempt.started_at));
 const {data:result,error:re}=await db.rpc("stage05_submit_attempt",{p_attempt_id:attempt.id,p_answers:body.answers,p_server_score:score,p_elapsed_ms:elapsed});
 if(re) return new Response(JSON.stringify({error:re.message,code:re.code}),{status:409,headers:cors});
 return new Response(JSON.stringify({status:result.status,score:result.server_score,elapsed_ms:result.elapsed_ms}),{status:200,headers:cors});
});