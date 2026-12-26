'use client';
import {useState} from 'react';
import type {EntryAnswer,ScenarioQuestion,CatchphraseOption,ApplicantCharacterCard} from '../../../../../packages/shared/src/entry-test';
import bank from '../../../../../supabase/seed/entry-test-questions.json';
import {supabase} from '../../lib/supabase/client';
type Props={seasonId?:string};
export default function ApplicantEntryTest({seasonId}:Props){
 const questions=bank as ScenarioQuestion[];
 const [answers,setAnswers]=useState<EntryAnswer[]>([]);
 const [step,setStep]=useState(0);
 const [options,setOptions]=useState<CatchphraseOption[]>([]);
 const [loadingOptions,setLoadingOptions]=useState(false);
 const [busy,setBusy]=useState(false);const [error,setError]=useState('');
 const [result,setResult]=useState<{character:ApplicantCharacterCard;attemptNumber:number}|null>(null);
 const current=questions[step];
 async function next(){
  if(step===7){
   setLoadingOptions(true);setError('');
   try{
    const {data,error:invokeError}=await supabase.functions.invoke('submit-entry-test',{body:{action:'catchphrase-options',answers}});
    if(invokeError)throw new Error(invokeError.message);if(data?.error)throw new Error(data.error);
    setOptions(data.options as CatchphraseOption[]);setAnswers(prev=>prev.slice(0,8));setStep(8);
   }catch(e){setError(e instanceof Error?e.message:'Could not load character choices.');}
   finally{setLoadingOptions(false);}
  }else setStep(s=>s+1);
 }
 async function submit(){
  setBusy(true);setError('');
  try{
   const {data,error:invokeError}=await supabase.functions.invoke('submit-entry-test',{body:{answers,seasonId}});
   if(invokeError)throw new Error(invokeError.message);if(data?.error)throw new Error(data.error);
   setResult(data);
  }catch(e){setError(e instanceof Error?e.message:'Please try again.');}
  finally{setBusy(false);}
 }
 if(result)return <section className="mx-auto max-w-md space-y-4 p-4">
  <p className="text-xs font-bold uppercase tracking-widest">Your Gist House result · Attempt {result.attemptNumber}</p>
  <h1 className="text-3xl font-black">{result.character.name}</h1><p>{result.character.title??'Your house character'}</p>
  <p className="rounded-xl bg-neutral-100 p-4">{result.character.crazy_part}</p>
  <p className="text-lg font-bold">“{result.character.catchphrase}”</p>
  <div className="grid grid-cols-2 gap-2">{(['chaos','charm','strategy','temper'] as const).map(t=><div key={t} className="rounded-lg border p-3"><span>{t[0].toUpperCase()+t.slice(1)}</span><strong className="block text-xl">{result.character[t]}/10</strong></div>)}</div>
  <p className="text-sm text-neutral-600">This is your character preference, not your final assignment. Admin will make the final selection. Your character secret stays private until assignment or official reveal.</p>
  <ShareCard character={result.character}/>
 </section>;
 const isPick=step===8;
 const visibleOptions=isPick?options.map(o=>({id:o.slug,text:o.name+' — “'+o.catchphrase+'”'})):current.answers;
 return <main className="mx-auto flex min-h-[80svh] max-w-md flex-col p-4">
  <div className="mb-6 flex justify-between"><b>Gist House</b><span>{step+1} of 9</span></div>
  <div className="mb-6 h-1.5 rounded-full bg-neutral-200"><div className="h-full rounded-full bg-black" style={{width:((step+1)/9*100)+'%'}}/></div>
  <p className="mb-2 text-xs font-bold uppercase tracking-widest">{isPick?'Choose your house line':'Quick scenario'}</p>
  <h1 className="mb-6 text-2xl font-bold">{isPick?'Which catchphrase feels like you?':current.prompt}</h1>
  {loadingOptions?<p className="py-8 text-sm text-neutral-600">Finding your character choices…</p>:<div className="grid gap-3">{visibleOptions.map(o=>{const selected=answers[step]?.answerId===o.id;return <button key={o.id} onClick={()=>setAnswers(prev=>{const nextAnswers=prev.slice(0,step);nextAnswers[step]={questionId:step+1,answerId:o.id};return nextAnswers;})} className={'min-h-14 rounded-xl border p-4 text-left '+(selected?'border-black bg-neutral-100':'border-neutral-300')}>{o.text}</button>;})}</div>}
  {error&&<p role="alert" className="mt-3 text-sm text-red-700">{error}</p>}
  <div className="mt-auto flex gap-3 pt-8">
   <button className="min-h-12 flex-1 rounded-xl border" disabled={step===0||busy||loadingOptions} onClick={()=>setStep(s=>s-1)}>Back</button>
   {step<8?<button className="min-h-12 flex-1 rounded-xl bg-black text-white" disabled={!answers[step]||busy||loadingOptions} onClick={next}>{loadingOptions?'Loading…':'Next'}</button>:<button className="min-h-12 flex-1 rounded-xl bg-black text-white" disabled={!answers[8]||busy||loadingOptions} onClick={submit}>{busy?'Submitting…':'See my result'}</button>}
  </div>
 </main>;
}
function ShareCard({character}:{character:ApplicantCharacterCard}){
 async function share(){
  const canvas=document.createElement('canvas');canvas.width=1080;canvas.height=1350;const c=canvas.getContext('2d');if(!c)return;
  c.fillStyle='#111';c.fillRect(0,0,1080,1350);c.fillStyle='#f7d36b';c.font='bold 42px Arial';c.fillText('GIST HOUSE',80,110);
  c.fillStyle='#fff';c.font='bold 92px Arial';c.fillText(character.name,80,300,920);c.font='42px Arial';c.fillText(character.title??'Your house character',80,380);
  c.fillStyle='#f7d36b';c.font='bold 40px Arial';c.fillText('THE CRAZY PART',80,570);c.fillStyle='#fff';c.font='40px Arial';c.fillText(character.crazy_part.slice(0,55),80,640,900);
  c.fillStyle='#f7d36b';c.font='bold 40px Arial';c.fillText('HOUSE CATCHPHRASE',80,900);c.fillStyle='#fff';c.font='italic 48px Arial';c.fillText('“'+character.catchphrase+'”',80,980,900);
  c.fillStyle='#bbb';c.font='26px Arial';c.fillText('MY CHARACTER PREFERENCE • NOT FINAL CASTING',80,1260);
  const blob=await new Promise<Blob|null>(resolve=>canvas.toBlob(resolve,'image/png'));if(!blob)return;
  const file=new File([blob],'gist-house-character.png',{type:'image/png'});
  if(navigator.share&&navigator.canShare?.({files:[file]}))await navigator.share({files:[file],title:'My Gist House character'});
  else{const a=document.createElement('a');a.href=URL.createObjectURL(blob);a.download=file.name;a.click();URL.revokeObjectURL(a.href);}
 }
 return <button onClick={share} className="min-h-12 w-full rounded-xl bg-black p-3 font-semibold text-white">Share card for WhatsApp / Instagram</button>;
}