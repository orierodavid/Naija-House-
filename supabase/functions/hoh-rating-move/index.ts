import { createClient } from "https://esm.sh/@supabase/supabase-js@2.57.0";
const headers={"Access-Control-Allow-Origin":"*","Access-Control-Allow-Headers":"authorization, apikey, content-type","Content-Type":"application/json"};
Deno.serve(async(req:Request)=>{
 if(req.method==="OPTIONS") return new Response("ok",{headers});
 if(req.method!=="POST") return new Response(JSON.stringify({error:"POST required"}),{status:405,headers});
 const url=Deno.env.get("SUPABASE_URL"),key=Deno.env.get("SUPABASE_ANON_KEY"),auth=req.headers.get("Authorization");
 if(!url||!key||!auth) return new Response(JSON.stringify({error:"Authentication required"}),{status:401,headers});
 const db=createClient(url,key,{global:{headers:{Authorization:auth}}});
 const {data:{user},error}=await db.auth.getUser();
 if(error||!user||user.app_metadata?.role!=="housemate") return new Response(JSON.stringify({error:"Housemate role required"}),{status:403,headers});
 const body=await req.json().catch(()=>null);
 if(!body?.season_id||!Number.isInteger(body.week_number)||!body.target_user_id||![1,-1].includes(body.delta)) return new Response(JSON.stringify({error:"season_id, week_number, target_user_id and delta (+1 or -1) are required"}),{status:400,headers});
 const {data,error:rpcError}=await db.rpc("stage08_apply_hoh_rating_move",{p_season_id:body.season_id,p_week_number:body.week_number,p_target_user_id:body.target_user_id,p_delta:body.delta});
 if(rpcError) return new Response(JSON.stringify({error:rpcError.message,code:rpcError.code}),{status:409,headers});
 // The database RPC deliberately returns only a status, never the rating value.
 return new Response(JSON.stringify({status:data??"recorded"}),{status:200,headers});
});