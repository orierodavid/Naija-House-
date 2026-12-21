import {createClient} from 'https://esm.sh/@supabase/supabase-js@2.49.1';
import {scoreEntryTest} from './scoring.ts';
import bank from '../../seed/entry-test-questions.json' with {type:'json'};
const cors={'Access-Control-Allow-Origin':'*','Access-Control-Allow-Headers':'authorization,x-client-info,apikey,content-type','Access-Control-Allow-Methods':'POST,OPTIONS'};
const reply=(body:unknown,status=200)=>new Response(JSON.stringify(body),{status,headers:{...cors,'Content-Type':'application/json'}});
Deno.serve(async req=>{
 if(req.method==='OPTIONS')return new Response('ok',{headers:cors});
 if(req.method!=='POST')return reply({error:'Method not allowed'},405);
 try{
  const authorization=req.headers.get('Authorization');if(!authorization)return reply({error:'Sign in to take the test.'},401);
  const url=Deno.env.get('SUPABASE_URL')!,anon=Deno.env.get('SUPABASE_ANON_KEY')!,secret=Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!;
  const userClient=createClient(url,anon,{global:{headers:{Authorization:authorization}}});
  const {data:{user},error:authError}=await userClient.auth.getUser();if(authError||!user)return reply({error:'Your session has expired.'},401);
  const input=await req.json();const {scores,winner}=scoreEntryTest(input.answers,bank);
  const groups={chaos:['bimpe-fire','emeka-the-prophet','chidera-omo-lagos','baba-ibeji'],charm:['wale-showmance-king','slim-tall-tayo','hauwa-the-diva','iyabo-untouchable'],strategy:['sade-the-banker','mimi-gold','aunty-nkechi','pastor-tobi'],temper:['ngozi-dont-test-me','tunde-area-boy','coach-dayo']} as const;
  const slug=(groups[winner] as readonly string[]).find(x=>x===input.answers[8].answerId);if(!slug)return reply({error:'Choose a catchphrase from your result group.'},400);
  const admin=createClient(url,secret,{auth:{persistSession:false,autoRefreshToken:false}});
  const {data:result,error}=await admin.rpc('record_entry_test_result',{p_user_id:user.id,p_season_id:input.seasonId??null,p_answers:input.answers,p_trait_scores:scores,p_preferred_trait_group:winner,p_preferred_character_slug:slug});
  if(error)return reply({error:error.message.includes('Retake limit')?'You have used all available attempts.':error.message},error.message.includes('Retake limit')?409:400);
  const {data:character,error:cardError}=await admin.from('characters').select('id,slug,name,title,trait_group,chaos,charm,strategy,temper,crazy_part,catchphrase,catalog_version').eq('id',result.preferred_character_id).single();
  if(cardError||!character)return reply({error:'Result saved but character card unavailable.'},500);
  return reply({result,character,traitScores:scores,attemptNumber:result.attempt_number});
 }catch(e){return reply({error:e instanceof Error?e.message:'Unable to submit.'},400);}
});