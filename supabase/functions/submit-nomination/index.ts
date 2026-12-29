import { createClient } from "https://esm.sh/@supabase/supabase-js@2.57.0";
const headers={"Access-Control-Allow-Origin":"*","Access-Control-Allow-Headers":"authorization, apikey, content-type","Content-Type":"application/json"};
Deno.serve(async(req:Request)=>{
 if(req.method==="OPTIONS") return new Response("ok",{headers});
 if(req.method!=="POST") return new Response(JSON.stringify({error:"POST required"}),{status:405,headers});
 const url=Deno.env.get("SUPABASE_URL"),key=Deno.env.get("SUPABASE_ANON_KEY"),auth=req.headers.get("Authorization");
 if(!url||!key||!auth) return new Response(JSON.stringify({error:"Authentication required"}),{status:401,headers});
 const db=createClient(url,key,{global:{headers:{Authorization:auth}}});
 const {data:{user},error}=await db.auth.getUser();
 if(error||!user) return new Response(JSON.stringify({error:"Invalid session"}),{status:401,headers});
 if(user.app_metadata?.role!=="housemate") return new Response(JSON.stringify({error:"Housemate role required"}),{status:403,headers});
 const body=await req.json().catch(()=>null);
 if(!body?.round_id||!body?.first_choice_user_id||!body?.second_choice_user_id) return new Response(JSON.stringify({error:"round_id and two nominee choices are required"}),{status:400,headers});
 const {error:rpcError}=await db.rpc("stage08_submit_nomination",{p_round_id:body.round_id,p_first_choice:body.first_choice_user_id,p_second_choice:body.second_choice_user_id});
 if(rpcError) return new Response(JSON.stringify({error:rpcError.message,code:rpcError.code}),{status:409,headers});
 return new Response(JSON.stringify({status:"submitted"}),{status:200,headers});
});