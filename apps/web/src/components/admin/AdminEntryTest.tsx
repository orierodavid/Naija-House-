'use client';
import {useEffect,useState} from 'react';
import {supabase} from '../../lib/supabase/client';
type Applicant={id:string;user_id:string;attempt_number:number;preferred_trait_group:string;preferred_character_id:string;submitted_at:string;characters:{name:string}|null};
type Character={id:string;name:string;trait_group:string};
type Settings={enabled:boolean;max_attempts_per_applicant:number};
export default function AdminEntryTest({seasonId}:{seasonId:string}){
 const [rows,setRows]=useState<Applicant[]>([]);const [cards,setCards]=useState<Character[]>([]);
 const [selected,setSelected]=useState<Record<string,string>>({});const [error,setError]=useState('');
 const [busy,setBusy]=useState('');const [settings,setSettings]=useState<Settings>({enabled:true,max_attempts_per_applicant:2});
 const [settingsBusy,setSettingsBusy]=useState(false);
 async function load(){
  const [r,c,s]=await Promise.all([
   supabase.from('entry_test_results').select('id,user_id,attempt_number,preferred_trait_group,preferred_character_id,submitted_at,characters(name)').order('submitted_at',{ascending:false}),
   supabase.from('characters').select('id,name,trait_group').eq('active',true).order('name'),
   supabase.from('entry_test_settings').select('enabled,max_attempts_per_applicant').eq('id',true).single()
  ]);
  if(r.error||c.error||s.error){setError(r.error?.message??c.error?.message??s.error?.message??'Unable to load');return;}
  const latest=new Map<string,Applicant>();for(const item of (r.data??[]) as unknown as Applicant[])if(!latest.has(item.user_id))latest.set(item.user_id,item);
  setRows([...latest.values()]);setCards(c.data??[]);setSettings(s.data);
 }
 useEffect(()=>{void load();},[]);
 async function saveSettings(){
  setSettingsBusy(true);setError('');
  const {data:{user}}=await supabase.auth.getUser();
  if(!user){setError('Admin session expired.');setSettingsBusy(false);return;}
  const {error:e}=await supabase.from('entry_test_settings').update({
   enabled:settings.enabled,max_attempts_per_applicant:settings.max_attempts_per_applicant,
   updated_at:new Date().toISOString(),updated_by:user.id
  }).eq('id',true);
  if(e)setError(e.message);setSettingsBusy(false);
 }
 async function assign(row:Applicant){
  setBusy(row.id);setError('');
  const {error:e}=await supabase.rpc('admin_assign_entry_character',{
   p_result_id:row.id,p_season_id:seasonId,p_user_id:row.user_id,
   p_character_id:selected[row.id]??row.preferred_character_id
  });
  if(e)setError(e.message);else await load();setBusy('');
 }
 return <section className="space-y-4 p-4">
  <header><h1 className="text-2xl font-bold">Applicant character selection</h1><p className="text-sm text-neutral-600">Latest preference per applicant. Preferences are not assignments; choose the final character here.</p></header>
  <article className="space-y-3 rounded-xl border p-4">
   <h2 className="font-bold">Entry test settings</h2>
   <label className="flex min-h-11 items-center justify-between gap-3"><span>Accept new test attempts</span><input type="checkbox" checked={settings.enabled} onChange={e=>setSettings(v=>({...v,enabled:e.target.checked}))}/></label>
   <label className="block text-sm">Maximum total attempts per applicant
    <select className="mt-1 min-h-12 w-full rounded-lg border p-2" value={settings.max_attempts_per_applicant} onChange={e=>setSettings(v=>({...v,max_attempts_per_applicant:Number(e.target.value)}))}>
     {Array.from({length:10},(_,i)=>i+1).map(n=><option key={n} value={n}>{n} {n===1?'attempt':'attempts'}</option>)}
    </select>
   </label>
   <button disabled={settingsBusy} onClick={saveSettings} className="min-h-11 rounded-lg bg-black px-4 text-white">{settingsBusy?'Saving…':'Save settings'}</button>
  </article>
  {error&&<p role="alert" className="text-sm text-red-700">{error}</p>}
  {rows.map(row=><article key={row.id} className="space-y-3 rounded-xl border p-4">
   <p className="font-semibold">{row.user_id}</p><p className="text-sm">Latest attempt {row.attempt_number} · Preference: {row.characters?.name??row.preferred_trait_group}</p>
   <label className="block text-sm">Final character
    <select className="mt-1 min-h-12 w-full rounded-lg border p-2" value={selected[row.id]??row.preferred_character_id} onChange={e=>setSelected(v=>({...v,[row.id]:e.target.value}))}>
     {cards.map(c=><option key={c.id} value={c.id}>{c.name} · {c.trait_group}</option>)}
    </select>
   </label>
   <button disabled={busy===row.id} onClick={()=>assign(row)} className="min-h-11 rounded-lg bg-black px-4 text-white">{busy===row.id?'Saving…':'Confirm final assignment'}</button>
  </article>)}
 </section>;
}