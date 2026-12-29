import { createClient } from "https://esm.sh/@supabase/supabase-js@2.57.0";
const headers={"Access-Control-Allow-Origin":"*","Access-Control-Allow-Headers":"authorization, apikey, content-type, x-device-id, x-forwarded-for","Content-Type":"application/json"};
async function hmac(value:string,secret:string){const enc=new TextEncoder();const k=await crypto.subtle.importKey("raw",enc.encode(secret),{name:"HMAC",hash:"SHA-256"},false,["sign"]);const sig=await crypto.subtle.sign("HMAC",k,enc.encode(value));return [...new Uint8Array(sig)].map(x=>x.toString(16).padStart(2,"0")).join("");}
Deno.serve(async(req:Request)=>{
 if(req.method==="OPTIONS") return new Response("ok",{headers});
 if(req.method!=="POST") return new Response(JSON.stringify({error:"POST required"}),{status:405,headers});
 const url=Deno.env.get("SUPABASE_URL"),key=Deno.env.get("SUPABASE_ANON_KEY"),auth=req.headers.get("Authorization");
 if(!url||!key||!auth) return new Response(JSON.stringify({error:"Authentication required"}),{status:401,headers});
 const db=createClient(url,key,{global:{headers:{Authorization:auth}}});
 const {data:{user},error}=await db.auth.getUser();
 if(error||!user||user.app_metadata?.role!=="viewer") return new Response(JSON.stringify({error:"Verified viewer account required"}),{status:403,headers});
 const body=await req.json().catch(()=>null);
 if(!body?.round_id||!body?.idempotency_key||!Array.isArray(body.allocations)) return new Response(JSON.stringify({error:"round_id, idempotency_key and allocations are required"}),{status:400,headers});
 const secret=Deno.env.get("STAGE08_RISK_HASH_SECRET");
 if(!secret) return new Response(JSON.stringify({error:"Risk-signal hashing is not configured"}),{status:503,headers});
 const ip=(req.headers.get("cf-connecting-ip")??req.headers.get("x-real-ip")??req.headers.get("x-forwarded-for")?.split(",")[0]??"").trim();
 const device=req.headers.get("x-device-id")??"";
 const [ipHash,deviceHash]=await Promise.all([
  ip?hmac("ip:"+ip,secret):Promise.resolve(null),
  device?hmac("device:"+device,secret):Promise.resolve(null)
 ]);
 const {data,error:rpcError}=await db.rpc("stage08_cast_votes",{
  p_round_id:body.round_id,p_idempotency_key:body.idempotency_key,p_allocations:body.allocations,
  p_ip_hash:ipHash,p_device_hash:deviceHash
 });
 if(rpcError) return new Response(JSON.stringify({error:rpcError.message,code:rpcError.code}),{status:rpcError.code==="42900"?429:409,headers});
 return new Response(JSON.stringify(data),{status:200,headers});
});