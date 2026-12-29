"use client";

import { useCallback, useEffect, useMemo, useState } from "react";
import { createClient } from "../../lib/supabase/client";
import { RoleRoster } from "../chores/RoleRoster";
import { ChoreNoticeCard } from "../chores/ChoreNoticeCard";
import { CookSelectionPanel } from "../chores/CookSelectionPanel";
import { CookingSessionForm } from "../cooking/CookingSessionForm";
import { MealJudgingPanel } from "../cooking/MealJudgingPanel";
import { MealJudgingAdminControl } from "../cooking/MealJudgingAdminControl";
import { MealResultCard } from "../cooking/MealResultCard";
import { PantryAdminControl } from "./PantryAdminControl";

type HouseRole = "cook" | "cleaner" | "shopper" | "waste_manager";
type Session = {id:string;dish_name:string;portions:number;spent_ngn:number;budget_snapshot_ngn:number;status:string;judging_opens_at:string|null;judging_closes_at:string|null;final_scores:any;verdict:string|null};
type Chore = {id:string;housemate_user_id:string;chore_key:string;chore_date:string;status:"assigned"|"completed"|"skipped"|"excused";excuse_reason:string|null;role:string};
type Housemate = {user_id:string;name:string};
const roles:HouseRole[]=["cook","cleaner","shopper","waste_manager"];
const money=(n:number)=>"₦"+Number(n||0).toLocaleString("en-NG");

export function Stage06Workspace({audience="housemate"}:{audience?:"housemate"|"viewer"}) {
  const supabase=useMemo(()=>createClient(),[]);
  const [user,setUser]=useState<any>(null);
  const [role,setRole]=useState("");
  const [seasonId,setSeasonId]=useState("");
  const [week,setWeek]=useState(1);
  const [housemates,setHousemates]=useState<Housemate[]>([]);
  const [assignments,setAssignments]=useState<any[]>([]);
  const [cookWindow,setCookWindow]=useState<any>(null);
  const [weeklyState,setWeeklyState]=useState<any>(null);
  const [saveTarget,setSaveTarget]=useState("");
  const [pantry,setPantry]=useState<any[]>([]);
  const [budget,setBudget]=useState(50000);
  const [spent,setSpent]=useState(0);
  const [sessions,setSessions]=useState<Session[]>([]);
  const [chores,setChores]=useState<Chore[]>([]);
  const [myRating,setMyRating]=useState<any>(null);
  const [settings,setSettings]=useState<any>(null);
  const [loading,setLoading]=useState(true);
  const [error,setError]=useState("");
  const [notice,setNotice]=useState("");
  const [adminReason,setAdminReason]=useState("");
  const [adminRole,setAdminRole]=useState<HouseRole>("cleaner");
  const [adminPerson,setAdminPerson]=useState("");
  const [adminBudget,setAdminBudget]=useState("50000");
  const [adminPenalty,setAdminPenalty]=useState("2");
  const [adminMinutes,setAdminMinutes]=useState("30");
  const [adminChaos,setAdminChaos]=useState("10");

  const call=useCallback(async(name:string,args:Record<string,unknown>={})=>{
    const {data,error}=await supabase.rpc(name,args);
    if(error) throw error;
    return data;
  },[supabase]);

  const refresh=useCallback(async(silent=false)=>{
    if(!silent)setLoading(true);setError("");
    try {
      const {data:{user:current},error:authError}=await supabase.auth.getUser();
      if(authError||!current) throw new Error("Sign in to access the house.");
      setUser(current);setRole(String(current.app_metadata?.role||""));
      const {data:season,error:seasonError}=await supabase.from("seasons").select("id,current_week,phase").in("phase",["live","finale"]).order("created_at",{ascending:false}).limit(1).maybeSingle();
      if(seasonError) throw seasonError;
      if(!season) throw new Error("There is no live season at the moment.");
      setSeasonId(season.id);setWeek(Number(season.current_week||1));
      const [{data:roster,error:rosterError},{data:roleRows,error:roleError},{data:pantryRows,error:pantryError},{data:priceRows,error:priceError},{data:budgetRow,error:budgetError},{data:settingRow,error:settingError},{data:mealRows,error:mealError},{data:choreRows,error:choreError},{data:weeklyRow,error:weeklyStateError}] = await Promise.all([
        supabase.from("housemates").select("user_id,character_id,characters(name)").eq("season_id",season.id).eq("status","active"),
        supabase.from("weekly_house_roles").select("role,housemate_user_id,assignment_method,reason").eq("season_id",season.id).eq("week_number",season.current_week),
        supabase.from("pantry_items").select("id,name,unit,active").eq("active",true).order("name"),
        supabase.from("pantry_prices").select("pantry_item_id,price_ngn,effective_from").order("effective_from",{ascending:false}),
        supabase.from("weekly_food_budgets").select("budget_ngn").eq("season_id",season.id).eq("week_number",season.current_week).maybeSingle(),
        supabase.from("stage06_settings").select("*").eq("season_id",season.id).maybeSingle(),
        supabase.from("cooking_sessions").select("id,dish_name,portions,spent_ngn,budget_snapshot_ngn,status,judging_opens_at,judging_closes_at,final_scores,verdict,cook_user_id").eq("season_id",season.id).eq("week_number",season.current_week).order("created_at",{ascending:false}),
        audience==="viewer" ? Promise.resolve({data:[],error:null} as any) : supabase.from("chore_assignments").select("id,housemate_user_id,chore_key,chore_date,status,excuse_reason,role").eq("season_id",season.id).eq("week_number",season.current_week).order("chore_date",{ascending:false}),
        supabase.from("weekly_state").select("hoh_user_id,immunity_winner_user_id,saved_housemate_user_id").eq("season_id",season.id).eq("week_number",season.current_week).maybeSingle()
      ]);
      for(const e of [rosterError,roleError,pantryError,priceError,budgetError,settingError,mealError,choreError,weeklyStateError]) if(e) throw e;
      setWeeklyState(weeklyRow||null);
      const people=(roster||[]).map((h:any)=>({user_id:h.user_id,name:h.characters?.name||"Housemate"}));
      setHousemates(people);
      setAssignments((roleRows||[]).map((r:any)=>({...r,housemateUserId:r.housemate_user_id,displayName:people.find((h:any)=>h.user_id===r.housemate_user_id)?.name||"Housemate",method:r.assignment_method})));
      const latest=new Map<string,number>();
      for(const p of priceRows||[]) if(!latest.has(p.pantry_item_id)) latest.set(p.pantry_item_id,Number(p.price_ngn));
      setPantry((pantryRows||[]).filter((p:any)=>latest.has(p.id)).map((p:any)=>({id:p.id,name:p.name,unit:p.unit,currentPriceNgn:latest.get(p.id)})));
      const currentBudget=Number(budgetRow?.budget_ngn??settingRow?.weekly_food_budget_ngn??50000);
      setBudget(currentBudget);setAdminBudget(String(currentBudget));
      setSettings(settingRow);setAdminPenalty(String(settingRow?.skipped_chore_penalty??2));setAdminMinutes(String(settingRow?.meal_judging_minutes??30));setAdminChaos(String(settingRow?.chaos_disaster_base_percent??10));
      const meals=(mealRows||[]) as Session[];setSessions(meals);setSpent(meals.reduce((n:any,m:any)=>n+Number(m.spent_ngn||0),0));
      setChores(choreRows||[]);
      if(audience==="housemate" && (current.app_metadata?.role==="admin" || current.id)) {
        const {data:w}=await supabase.from("stage06_cook_selection_windows").select("*").eq("season_id",season.id).eq("week_number",season.current_week).maybeSingle();
        setCookWindow(w);
      }
      const activeMeal=meals.find(m=>m.judging_opens_at && m.judging_closes_at && new Date(m.judging_closes_at)>new Date());
      if(audience==="viewer" && activeMeal) {
        const {data:rating,error:ratingError}=await supabase.from("meal_viewer_ratings").select("taste,portions,budget,creativity").eq("session_id",activeMeal.id).eq("viewer_user_id",current.id).maybeSingle();
        if(ratingError) throw ratingError;
        setMyRating(rating);
      }
    } catch(e) { setError(e instanceof Error?e.message:"Could not load Stage 6 data."); }
    finally { if(!silent)setLoading(false); }
  },[supabase,audience]);

  useEffect(()=>{void refresh();},[refresh]);
  useEffect(()=>{
    if(!seasonId)return;
    const channel=supabase.channel("stage06-live-"+seasonId)
      .on("postgres_changes",{event:"*",schema:"public",table:"weekly_house_roles",filter:"season_id=eq."+seasonId},()=>void refresh(true))
      .on("postgres_changes",{event:"*",schema:"public",table:"chore_assignments",filter:"season_id=eq."+seasonId},()=>void refresh())
      .on("postgres_changes",{event:"*",schema:"public",table:"cooking_sessions",filter:"season_id=eq."+seasonId},()=>void refresh())
      .on("postgres_changes",{event:"*",schema:"public",table:"stage06_cook_selection_windows",filter:"season_id=eq."+seasonId},()=>void refresh())
      .subscribe();
    return ()=>{void supabase.removeChannel(channel)};
  },[supabase,seasonId,refresh]);
  useEffect(()=>{
    const pending=cookWindow?.status==="pending";
    const judging=sessions.some(s=>s.status==="judging");
    if(!pending&&!judging)return;
    const timer=window.setInterval(()=>void refresh(true),10000);
    return ()=>window.clearInterval(timer);
  },[cookWindow?.status,sessions,refresh]);

  const activeSession=sessions.find(s=>s.status==="judging" && s.judging_opens_at && s.judging_closes_at && new Date(s.judging_closes_at)>new Date());
  const isAdmin=role==="admin";
  const isViewer=role==="viewer"||audience==="viewer";
  const isHousemate=role==="housemate";
  const activeHousemates=housemates.map(h=>({userId:h.user_id,displayName:h.name}));
  const ownChores=chores.filter(c=>c.status==="assigned"||c.status==="skipped"||c.status==="completed"||c.status==="excused");
  const budgetRemaining=Math.max(0,budget-spent);

  async function saveHousemate() {
    if(!saveTarget) throw new Error("Choose an active housemate to save.");
    await call("stage05_save_housemate",{p_season_id:seasonId,p_week_number:week,p_saved_housemate_user_id:saveTarget});
    setNotice("Immunity save confirmed.");setSaveTarget("");await refresh(true);
  }
  async function chooseCook(id:string) {
    const data=await call("stage06_hoh_choose_cook",{p_season_id:seasonId,p_week:week,p_housemate_user_id:id});
    await refresh(true);return data;
  }
  async function cook(dish:string,portions:number,items:{pantryItemId:string;quantity:number}[]) {
    await call("stage06_create_cooking_session",{p_season_id:seasonId,p_week:week,p_dish_name:dish,p_portions:portions,p_items:items.map(x=>({pantry_item_id:x.pantryItemId,quantity:x.quantity}))});
    setNotice("Meal saved. Admin can now open viewer judging.");await refresh();
  }
  async function submitRating(scores:{taste:number;portions:number;budget:number;creativity:number}) {
    if(!activeSession) throw new Error("There is no open meal to rate.");
    await call("stage06_submit_meal_rating",{p_session_id:activeSession.id,p_taste:scores.taste,p_portions:scores.portions,p_budget:scores.budget,p_creativity:scores.creativity});
    setMyRating(scores);await refresh(true);
  }
  async function openJudging() {
    // Read the candidate directly at click time: the workspace list can be stale
    // after the cook submits a meal or after a realtime refresh is in flight.
    const {data:session,error:sessionError}=await supabase.from("cooking_sessions")
      .select("id,status")
      .eq("season_id",seasonId)
      .eq("week_number",week)
      .eq("status","cooked")
      .order("created_at",{ascending:false})
      .limit(1)
      .maybeSingle();
    if(sessionError) throw sessionError;
    if(!session) throw new Error("No cooked meal is waiting for judging. Refresh the page and try again.");
    const { data: settingsRow, error: settingsError } = await supabase
      .from("stage06_settings")
      .select("meal_judging_minutes")
      .eq("season_id", seasonId)
      .maybeSingle();
    if (settingsError) throw settingsError;
    const minutes = Number(settingsRow?.meal_judging_minutes);
    if (!Number.isFinite(minutes) || minutes < 1) {
      throw new Error("Meal judging duration must be at least one minute.");
    }
    const openedAt = new Date().toISOString();
    const closesAt = new Date(Date.now() + minutes * 60_000).toISOString();
    // This conditional update is atomic and protected by the existing admin-only
    // cooking_sessions RLS policy. It avoids waiting on the legacy RPC transition.
    const { data: updated, error: updateError } = await supabase
      .from("cooking_sessions")
      .update({ status: "judging", judging_opens_at: openedAt, judging_closes_at: closesAt, updated_at: openedAt })
      .eq("id", session.id)
      .eq("status", "cooked")
      .select("judging_closes_at")
      .maybeSingle();
    if (updateError) throw updateError;
    let closes = updated?.judging_closes_at ?? null;
    if (!closes) {
      const { data: raced, error: raceError } = await supabase
        .from("cooking_sessions")
        .select("status,judging_closes_at")
        .eq("id", session.id)
        .maybeSingle();
      if (raceError) throw raceError;
      if (raced?.status !== "judging" || !raced.judging_closes_at) {
        throw new Error("Could not open the meal judging window.");
      }
      closes = raced.judging_closes_at;
    }
    await refresh(true);
    return String(closes);
  }
  async function completeChore(id:string){await call("stage06_complete_chore",{p_chore_id:id});setNotice("Chore marked complete.");await refresh();}
  async function skipChore(id:string){await call("stage06_record_chore_skip",{p_chore_id:id});setNotice("Skipped chore recorded.");await refresh();}
  async function excuseChore(id:string){if(!adminReason.trim())throw new Error("Enter an admin reason first.");await call("stage06_excuse_chore",{p_chore_id:id,p_reason:adminReason.trim()});setAdminReason("");await refresh();setNotice("Chore excused.");}
  async function generateChores(){await call("stage06_generate_daily_chores",{p_season_id:seasonId,p_week:week,p_chore_date:new Date().toLocaleDateString("en-CA",{timeZone:"Africa/Lagos"})});setNotice("Today's chores generated.");await refresh();}
  async function assignRole(){if(!adminPerson||!adminReason.trim())throw new Error("Choose a housemate and enter an override reason.");await call("stage06_assign_role",{p_season_id:seasonId,p_week:week,p_role:adminRole,p_housemate_user_id:adminPerson,p_reason:adminReason.trim()});setNotice("Role override saved.");setAdminReason("");await refresh();}
  async function claimRole(roleName:HouseRole){await call("stage06_wager_claim_role",{p_season_id:seasonId,p_week:week,p_role:roleName});setNotice("Wager perk role claimed.");await refresh();}
  async function saveSettings(){
    const {error}=await supabase.from("stage06_settings").update({weekly_food_budget_ngn:Number(adminBudget),skipped_chore_penalty:Number(adminPenalty),meal_judging_minutes:Number(adminMinutes),chaos_disaster_base_percent:Number(adminChaos)}).eq("season_id",seasonId);
    if(error)throw error;
    await call("stage06_set_weekly_budget",{p_season_id:seasonId,p_week:week,p_budget:Number(adminBudget)});
    setNotice("Stage 6 settings saved.");await refresh();
  }

  if(loading) return <main className="mx-auto max-w-xl p-5">Loading house kitchen and chores…</main>;
  if(error) return <main className="mx-auto max-w-xl space-y-3 p-5"><p role="alert" className="rounded-xl border border-red-300 p-3 text-red-800">{error}</p><button className="rounded-xl border p-3" onClick={()=>void refresh()}>Try again</button></main>;
  if(audience==="viewer" && role!=="viewer") return <main className="mx-auto max-w-xl p-5"><p role="alert" className="rounded-xl border p-4">Viewer meal judging is available to signed-in viewer accounts only.</p></main>;
  if(audience==="housemate" && role!=="housemate" && role!=="admin") return <main className="mx-auto max-w-xl p-5"><p role="alert" className="rounded-xl border p-4">This area is for signed-in housemates and admins.</p></main>;
  const runAction=async(action:()=>Promise<unknown>)=>{setError("");try{await action()}catch(e){setError(e instanceof Error?e.message:"The action could not be completed.")}};

  return <main className="mx-auto max-w-xl space-y-5 p-4 pb-12">
    <header><p className="text-xs font-semibold uppercase tracking-wide text-neutral-500">Gist House · Week {week}</p><h1 className="text-2xl font-bold">{isViewer?"House Kitchen":"Kitchen & Chores"}</h1><p className="text-sm text-neutral-600">Signed in as {user?.email||role||"member"} · {money(budgetRemaining)} food budget remaining</p></header>
    {notice&&<p role="status" className="rounded-xl bg-green-50 p-3 text-sm">{notice}</p>}
    {!isViewer&&isHousemate&&weeklyState?.immunity_winner_user_id===user.id&&!weeklyState?.saved_housemate_user_id&&<section className="space-y-3 rounded-xl border border-amber-300 bg-amber-50 p-4">
      <h2 className="font-semibold">Use your immunity save</h2>
      <p className="text-sm">Choose one other active housemate to save this week. This action can only be used once.</p>
      <label className="block text-sm font-medium">Housemate to save<select className="mt-2 w-full rounded-lg border p-3" value={saveTarget} onChange={event=>setSaveTarget(event.target.value)}><option value="">Select a housemate</option>{activeHousemates.filter(person=>person.userId!==user.id).map(person=><option key={person.userId} value={person.userId}>{person.displayName}</option>)}</select></label>
      <button type="button" disabled={!saveTarget} onClick={()=>void runAction(saveHousemate)} className="rounded-lg bg-black px-4 py-3 text-sm font-semibold text-white disabled:opacity-50">Confirm immunity save</button>
    </section>}
    {!isViewer&&<section className="space-y-3">
      {cookWindow&&<CookSelectionPanel window={{seasonId,weekNumber:week,hohUserId:cookWindow.hoh_user_id,openedAt:cookWindow.opened_at,closesAt:cookWindow.closes_at,status:cookWindow.status,cookUserId:cookWindow.cook_user_id,assignedAt:cookWindow.assigned_at,failureReason:cookWindow.failure_reason}} viewerUserId={user.id} activeHousemates={activeHousemates} onChooseCook={chooseCook}/>}
      <RoleRoster assignments={assignments} warning={housemates.length<4?"Fewer than four active housemates: admin must decide role allocation.":null}/>
    </section>}
    {!isViewer&&isHousemate&&<section className="space-y-3">
      <h2 className="font-semibold">Your daily chores</h2>
      {ownChores.filter(c=>c.housemate_user_id===user.id).map(c=><article key={c.id} className="rounded-xl border p-3 space-y-2"><div className="flex justify-between"><b>{c.chore_key.replaceAll("_"," ")}</b><span className="text-xs capitalize">{c.status}</span></div><p className="text-xs text-neutral-500">{c.chore_date}</p>{c.status==="assigned"&&<div className="flex gap-2"><button className="rounded-lg bg-black px-3 py-2 text-sm text-white" onClick={()=>void runAction(()=>completeChore(c.id))}>Complete</button></div>}</article>)}
      {!ownChores.some(c=>c.housemate_user_id===user.id)&&<p className="text-sm text-neutral-500">No chores assigned yet.</p>}
    </section>}
    {!isViewer&&<section className="space-y-3">
      <h2 className="font-semibold">House kitchen</h2>
      {assignments.some((a:any)=>a.role==="cook"&&a.housemateUserId===user.id)&&<CookingSessionForm pantry={pantry} budgetRemainingNgn={budgetRemaining} onCook={cook}/>}
      {sessions.map(s=><MealResultCard key={s.id} dishName={s.dish_name} spentNgn={Number(s.spent_ngn)} budgetNgn={Number(s.budget_snapshot_ngn)} scores={s.final_scores?{...s.final_scores,viewer_count:Number(s.final_scores.viewer_count||0)}:null} verdict={s.verdict}/>)}
    </section>}
    {isViewer&&<section className="space-y-3">
      {sessions.map(s=><MealResultCard key={s.id} dishName={s.dish_name} spentNgn={Number(s.spent_ngn)} budgetNgn={Number(s.budget_snapshot_ngn)} scores={s.final_scores?{...s.final_scores,viewer_count:Number(s.final_scores.viewer_count||0)}:null} verdict={s.verdict}/>)}
      {activeSession&&activeSession.judging_closes_at&&<MealJudgingPanel key={activeSession.id} sessionId={activeSession.id} closesAt={activeSession.judging_closes_at} initialRating={myRating} onSubmit={submitRating}/>}
      {!activeSession&&<p className="rounded-xl border p-4 text-sm">Viewer judging is not open right now.</p>}
    </section>}
    {isAdmin&&<section className="space-y-3 rounded-2xl border p-4">
      <h2 className="font-semibold">Stage 6 admin controls</h2>
      <MealJudgingAdminControl onOpen={openJudging}/>
      <PantryAdminControl/>
      <button className="w-full rounded-xl border p-3" onClick={()=>void runAction(generateChores)}>Generate today’s chores</button><button className="w-full rounded-xl border p-3" disabled={cookWindow?.status==="pending"} onClick={()=>void runAction(async()=>{const result=await call("stage06_randomize_remaining_roles",{p_season_id:seasonId,p_week:week});if(result?.warning)throw new Error(result.warning);setNotice("Remaining roles assigned.");await refresh()})}>Randomize remaining roles</button>
      <div className="space-y-2"><h3 className="font-medium">Override a weekly role</h3><select className="w-full rounded-lg border p-2" value={adminRole} onChange={e=>setAdminRole(e.target.value as HouseRole)}>{roles.map(r=><option key={r} value={r} disabled={r==="cook"&&cookWindow?.status==="pending"}>{r.replaceAll("_"," ")}{r==="cook"&&cookWindow?.status==="pending"?" (HOH choice window open)":""}</option>)}</select><select className="w-full rounded-lg border p-2" value={adminPerson} onChange={e=>setAdminPerson(e.target.value)}><option value="">Select active housemate</option>{activeHousemates.map(h=><option key={h.userId} value={h.userId}>{h.displayName}</option>)}</select><textarea className="w-full rounded-lg border p-2" placeholder="Required override / excuse reason" value={adminReason} onChange={e=>setAdminReason(e.target.value)}/><button className="rounded-xl bg-black p-3 text-white" onClick={()=>void runAction(assignRole)}>Save role override</button></div>
      <div className="space-y-2"><h3 className="font-medium">Stage 6 settings</h3>{[{label:"Weekly food budget (₦)",value:adminBudget,set:setAdminBudget},{label:"Skipped chore penalty (House Cred)",value:adminPenalty,set:setAdminPenalty},{label:"Meal judging minutes",value:adminMinutes,set:setAdminMinutes},{label:"Chaos disaster base chance (%)",value:adminChaos,set:setAdminChaos}].map(x=><label key={x.label} className="block text-sm">{x.label}<input className="mt-1 w-full rounded-lg border p-2" type="number" min="0" value={x.value} onChange={e=>x.set(e.target.value)}/></label>)}<button className="w-full rounded-xl bg-black p-3 text-white" onClick={()=>void runAction(saveSettings)}>Save settings</button></div>
      {chores.filter(c=>c.status==="assigned"||c.status==="skipped").map(c=><div key={c.id} className="rounded-lg border p-2"><ChoreNoticeCard chore={c.chore_key} date={c.chore_date} status={c.status}/><div className="mt-2 flex gap-2">{c.status==="assigned"&&<button className="rounded-lg border p-2 text-sm" onClick={()=>void runAction(()=>skipChore(c.id))}>Record skip</button>}<button className="rounded-lg border p-2 text-sm" onClick={()=>void runAction(()=>excuseChore(c.id))}>Excuse this chore</button></div></div>)}
    </section>}
    {!isViewer&&isHousemate&&<section className="rounded-xl border p-3"><h3 className="font-medium">Wager perk role</h3><p className="text-xs text-neutral-500">If you won the wager, you may claim one available non-cook role.</p><div className="mt-2 flex flex-wrap gap-2">{(["cleaner","shopper","waste_manager"] as HouseRole[]).map(r=><button key={r} className="rounded-lg border px-3 py-2 text-sm" onClick={()=>void runAction(()=>claimRole(r))}>{r.replaceAll("_"," ")}</button>)}</div></section>}
  </main>;
}
