function hex(bytes:Uint8Array){return [...bytes].map(x=>x.toString(16).padStart(2,"0")).join("");}
function fromHex(value:string){const out=new Uint8Array(value.length/2);for(let i=0;i<out.length;i++)out[i]=parseInt(value.slice(i*2,i*2+2),16);return out;}
function constantTimeEqual(a:Uint8Array,b:Uint8Array){if(a.length!==b.length)return false;let diff=0;for(let i=0;i<a.length;i++)diff|=a[i]^b[i];return diff===0;}
export async function signPaystackPayload(secret:string,timestamp:string,rawBody:Uint8Array):Promise<string>{
 const key=await crypto.subtle.importKey("raw",new TextEncoder().encode(secret),{name:"HMAC",hash:"SHA-512"},false,["sign"]);
 const prefix=new TextEncoder().encode(timestamp+".");const message=new Uint8Array(prefix.length+rawBody.length);message.set(prefix);message.set(rawBody,prefix.length);
 return hex(new Uint8Array(await crypto.subtle.sign("HMAC",key,message)));
}
export async function verifyPaystackSignature(rawBody:Uint8Array,header:string|null,secret:string,nowSeconds=Math.floor(Date.now()/1000)):Promise<boolean>{
 if(!(rawBody instanceof Uint8Array)||typeof header!=="string"||!secret.startsWith("whsec_"))return false;
 let timestamp:string|null=null;const signatures:string[]=[];
 for(const part of header.split(",")){
  const i=part.indexOf("=");if(i<0)continue;
  const key=part.slice(0,i).trim(),value=part.slice(i+1).trim();
  if(key==="t"){if(timestamp!==null||!/^[0-9]+$/.test(value))return false;timestamp=value;}
  else if(key==="v1"){const j=value.indexOf(":");if(j<=0)continue;const sig=value.slice(j+1);if(/^[0-9a-f]{128}$/.test(sig))signatures.push(sig);}
 }
 if(!timestamp||signatures.length===0)return false;
 const seconds=Number(timestamp);if(!Number.isSafeInteger(seconds)||Math.abs(nowSeconds-seconds)>300)return false;
 const expected=fromHex(await signPaystackPayload(secret,timestamp,rawBody));
 return signatures.some(value=>constantTimeEqual(expected,fromHex(value)));
}