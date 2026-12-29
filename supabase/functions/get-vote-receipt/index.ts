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
 const body=await req.json().catch(()=>null);
 if(!body?.payment_id) return new Response(JSON.stringify({error:"payment_id required"}),{status:400,headers});
 const {data,error:rpcError}=await db.rpc("stage08_get_vote_receipt",{p_payment_id:body.payment_id});
 if(rpcError) return new Response(JSON.stringify({error:rpcError.message}),{status:404,headers});
 return new Response(JSON.stringify(data),{status:200,headers});
});