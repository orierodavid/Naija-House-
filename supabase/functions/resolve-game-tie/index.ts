import { createClient } from "https://esm.sh/@supabase/supabase-js@2.57.0";
const cors={"Access-Control-Allow-Origin":"*","Access-Control-Allow-Headers":"authorization, apikey, content-type","Content-Type":"application/json"};
Deno.serve(async(req:Request)=>{
 if(req.method==="OPTIONS") return new Response("ok",{headers:cors});
 if(req.method!=="POST") return new Response(JSON.stringify({error:"POST required"}),{status:405,headers:cors});
 const url=Deno.env.get("SUPABASE_URL")!,anon=Deno.env.get("SUPABASE_ANON_KEY")!;
 const auth=req.headers.get("Authorization"); if(!auth) return new Response(JSON.stringify({error:"Authentication required"}),{status:401,headers:cors});
 const db=createClient(url,anon,{global:{headers:{Authorization:auth}}});
 const {data:{user},error:ue}=await db.auth.getUser(); if(ue||!user||user.app_metadata?.role!=="admin") return new Response(JSON.stringify({error:"Admin only"}),{status:403,headers:cors});
 const body=await req.json().catch(()=>null); if(!body?.session_id||!body?.reason) return new Response(JSON.stringify({error:"session_id and reason required"}),{status:400,headers:cors});
 const {data:s,error:se}=await db.from("game_sessions").select("session_type").eq("id",body.session_id).single();
 if(se) return new Response(JSON.stringify({error:"Game session not found"}),{status:404,headers:cors});
 const rpc=s.session_type==="wager_tiebreaker"?"stage05_resolve_wager_tie":"stage05_resolve_hoh_tie";
 if(rpc==="stage05_resolve_hoh_tie"&&!body.winner_user_id) return new Response(JSON.stringify({error:"winner_user_id required for an HOH tie"}),{status:400,headers:cors});
 const args=rpc==="stage05_resolve_wager_tie"
  ?{p_session_id:body.session_id,p_winner_user_id:body.winner_user_id??null,p_loser_user_id:body.loser_user_id??null,p_reason:body.reason}
  :{p_session_id:body.session_id,p_winner_user_id:body.winner_user_id,p_reason:body.reason};
 const {error}=await db.rpc(rpc,args); if(error) return new Response(JSON.stringify({error:error.message,code:error.code}),{status:409,headers:cors});
 return new Response(JSON.stringify({status:"resolved"}),{status:200,headers:cors});
});