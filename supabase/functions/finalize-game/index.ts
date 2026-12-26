import { createClient } from "https://esm.sh/@supabase/supabase-js@2.57.0";
const cors={"Access-Control-Allow-Origin":"*","Access-Control-Allow-Headers":"authorization, apikey, content-type","Content-Type":"application/json"};
Deno.serve(async(req:Request)=>{
 if(req.method==="OPTIONS") return new Response("ok",{headers:cors});
 if(req.method!=="POST") return new Response(JSON.stringify({error:"POST required"}),{status:405,headers:cors});
 const url=Deno.env.get("SUPABASE_URL")!,anon=Deno.env.get("SUPABASE_ANON_KEY")!,service=Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
 const auth=req.headers.get("Authorization"); if(!auth) return new Response(JSON.stringify({error:"Authentication required"}),{status:401,headers:cors});
 const caller=createClient(url,anon,{global:{headers:{Authorization:auth}}});
 const {data:{user},error:ue}=await caller.auth.getUser(); if(ue||!user||user.app_metadata?.role!=="admin") return new Response(JSON.stringify({error:"Admin only"}),{status:403,headers:cors});
 const body=await req.json().catch(()=>null); if(!body?.session_id) return new Response(JSON.stringify({error:"session_id required"}),{status:400,headers:cors});
 const db=createClient(url,service);
 const {data:s,error:se}=await db.from("game_sessions").select("session_type,status,result").eq("id",body.session_id).single(); if(se) return new Response(JSON.stringify({error:se.message}),{status:404,headers:cors});
 if(s.status==="completed") return new Response(JSON.stringify({...s.result,status:"completed"}),{status:200,headers:cors});
 if(s.status==="tiebreaker_pending") return new Response(JSON.stringify({...s.result,status:"tiebreaker_pending"}),{status:200,headers:cors});
 const fn=s.session_type.startsWith("hoh")?"stage05_finalize_hoh":"stage05_finalize_wager";
 const {data,error}=await db.rpc(fn,{p_session_id:body.session_id});
 if(error) return new Response(JSON.stringify({error:error.message,code:error.code}),{status:409,headers:cors});
 return new Response(JSON.stringify(data),{status:200,headers:cors});
});