'use client';
import {useMemo,useState} from 'react';
import type {EntryAnswer,ScenarioQuestion,TraitGroup,ApplicantCharacterCard} from '../../../../../packages/shared/src/entry-test';
import bank from '../../../../../supabase/seed/entry-test-questions.json';
type Props={seasonId?:string};
const groups:Record<TraitGroup,{slug:string;name:string;line:string}[]>={
chaos:[{slug:'bimpe-fire',name:'Bimpe',line:'I have receipts.'},{slug:'emeka-the-prophet',name:'Emeka',line:'I saw it in a dream.'},{slug:'chidera-omo-lagos',name:'Chidera',line:'Na Lagos born me.'},{slug:'baba-ibeji',name:'Baba Ibeji',line:'A proverb has two sides.'}],
charm:[{slug:'wale-showmance-king',name:'Wale',line:'Love is a strategy.'},{slug:'slim-tall-tayo',name:'Slim Tall Tayo',line:'Who, me? I dey sleep.'},{slug:'hauwa-the-diva',name:'Hauwa',line:'Fix the lighting first.'},{slug:'iyabo-untouchable',name:'Iyabo',line:'Madam President is speaking.'}],
strategy:[{slug:'sade-the-banker',name:'Sade',line:'Interest dey run.'},{slug:'mimi-gold',name:'Mimi Gold',line:'Strategy, darling.'},{slug:'aunty-nkechi',name:'Aunty Nkechi',line:'Rice for favour.'},{slug:'pastor-tobi',name:'Pastor Tobi',line:'God dey see una.'}],
temper:[{slug:'ngozi-dont-test-me',name:'Ngozi',line:"Don't test me o."},{slug:'tunde-area-boy',name:'Tunde',line:'Area na my area.'},{slug:'coach-dayo',name:'Coach Dayo',line:'5am, no excuses.'}]};
const traits:TraitGroup[]=['chaos','charm','strategy','temper'];
export default function ApplicantEntryTest({seasonId}:Props){
 const questions=bank as ScenarioQuestion[];const [answers,setAnswers]=useState<EntryAnswer[]>([]);const [step,setStep]=useState(0);
 const [busy,setBusy]=useState(false);const [error,setError]=useState('');
 const [result,setResult]=useState<{character:ApplicantCharacterCard;traitScores:Record<TraitGroup,number>}|null>(null);
 const current=questions[step];
 const group=useMemo(()=>{const s:Record<TraitGroup,number>={chaos:0,charm:0,strategy:0,temper:0};let latest:TraitGroup|null=null;
 answers.slice(0,8).forEach(a=>{const q=questions.find(x=>x.id===a.questionId);const o=q?.answers.find(x=>x.id===a.answerId);if(o){s[o.trait]++;latest=o.trait;}});
 const high=Math.max(...traits.map(t=>s[t]));return latest&&s[latest]===high?latest:traits.find(t=>s[t]===high)!;},[answers,questions]);
 async function submit(){setBusy(true);setError('');try{const {supabase}=await import('../../lib/supabase/client');const {data:{session}}=await supabase.auth.getSession();if(!session)throw new Error('Please sign in first.');
 const res=await fetch('/functions/v1/submit-entry-test',{method:'POST',headers:{'Content-Type':'application/json',Authorization:'Bearer '+session.access_token},body:JSON.stringify({answers,seasonId})});
 const body=await res.json();if(!res.ok)throw new Error(body.error??'Could not submit.');setResult(body);
 }catch(e){setError(e instanceof Error?e.message:'Please try again.');}finally{setBusy(false);}}
 if(result)return <section className="mx-auto max-w-md space-y-4 p-4"><p className="text-xs font-bold uppercase tracking-widest">Your Gist House result</p><h1 className="text-3xl font-black">{result.character.name}</h1><p>{result.character.title??'Your house character'}</p><p className="rounded-xl bg-neutral-100 p-4">{result.character.crazy_part}</p><p className="text-lg font-bold">“{result.character.catchphrase}”</p><div className="grid grid-cols-2 gap-2">{traits.map(t=><div key={t} className="rounded-lg border p-3"><span>{t[0].toUpperCase()+t.slice(1)}</span><strong className="block text-xl">{result.character[t]}/10</strong></div>)}</div><p className="text-sm text-neutral-600">This is your preference, not your final assignment. Admin will make the final selection. Your character secret stays private until assignment or official reveal.</p><ShareCard character={result.character}/></section>;
 const isPick=step===8;const options=isPick?groups[group].map(x=>({id:x.slug,text:x.name+' — “'+x.line+'”'})):current.answers;
 return <main className="mx-auto flex min-h-[80svh] max-w-md flex-col p-4"><div className="mb-6 flex justify-between"><b>Gist House</b><span>{step+1} of 9</span></div><div className="mb-6 h-1.5 rounded-full bg-neutral-200"><div className="h-full rounded-full bg-black" style={{width:((step+1)/9*100)+'%'}}/></div><p className="mb-2 text-xs font-bold uppercase tracking-widest">{isPick?'Choose your house line':'Quick scenario'}</p><h1 className="mb-6 text-2xl font-bold">{isPick?'Which catchphrase feels like you?':current.prompt}</h1><div className="grid gap-3">{options.map(o=>{const selected=answers[step]?.answerId===o.id;return <button key={o.id} onClick={()=>setAnswers(prev=>{const next=prev.slice(0,step);next[step]={questionId:step+1,answerId:o.id};return next;})} className={'min-h-14 rounded-xl border p-4 text-left '+(selected?'border-black bg-neutral-100':'border-neutral-300')}>{o.text}</button>;})}</div>{error&&<p role="alert" className="mt-3 text-sm text-red-700">{error}</p>}<div className="mt-auto flex gap-3 pt-8"><button className="min-h-12 flex-1 rounded-xl border" disabled={step===0||busy} onClick={()=>setStep(s=>s-1)}>Back</button>{step<8?<button className="min-h-12 flex-1 rounded-xl bg-black text-white" disabled={!answers[step]||busy} onClick={()=>setStep(s=>s+1)}>Next</button>:<button className="min-h-12 flex-1 rounded-xl bg-black text-white" disabled={!answers[8]||busy} onClick={submit}>{busy?'Submitting…':'See my result'}</button>}</div></main>;
}
function ShareCard({character}:{character:ApplicantCharacterCard}){
 async function share(){const canvas=document.createElement('canvas');canvas.width=1080;canvas.height=1350;const c=canvas.getContext('2d');if(!c)return;
 c.fillStyle='#111';c.fillRect(0,0,1080,1350);c.fillStyle='#f7d36b';c.font='bold 42px Arial';c.fillText('GIST HOUSE',80,110);
 c.fillStyle='#fff';c.font='bold 92px Arial';c.fillText(character.name,80,300,920);c.font='42px Arial';c.fillText(character.title??'Your house character',80,380);
 c.fillStyle='#f7d36b';c.font='bold 40px Arial';c.fillText('THE CRAZY PART',80,570);c.fillStyle='#fff';c.font='40px Arial';c.fillText(character.crazy_part.slice(0,55),80,640,900);
 c.fillStyle='#f7d36b';c.font='bold 40px Arial';c.fillText('HOUSE CATCHPHRASE',80,900);c.fillStyle='#fff';c.font='italic 48px Arial';c.fillText('“'+character.catchphrase+'”',80,980,900);
 c.fillStyle='#bbb';c.font='26px Arial';c.fillText('MY CHARACTER PREFERENCE • NOT FINAL CASTING',80,1260);
 const blob=await new Promise<Blob|null>(resolve=>canvas.toBlob(resolve,'image/png'));if(!blob)return;const file=new File([blob],'gist-house-character.png',{type:'image/png'});
 if(navigator.share&&navigator.canShare?.({files:[file]}))await navigator.share({files:[file],title:'My Gist House character'});else{const a=document.createElement('a');a.href=URL.createObjectURL(blob);a.download=file.name;a.click();URL.revokeObjectURL(a.href);}}
 return <button onClick={share} className="min-h-12 w-full rounded-xl bg-black p-3 font-semibold text-white">Share card for WhatsApp / Instagram</button>;
}