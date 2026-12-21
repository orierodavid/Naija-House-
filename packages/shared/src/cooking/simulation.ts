import type { CookingInput, CookingResult } from "./types";
export function simulateCooking(input:CookingInput, random:()=>number=Math.random):CookingResult {
 if(!input.dishName.trim() || input.portions<1 || input.ingredients.length===0) throw new Error("Dish, portions and ingredients are required");
 if(input.ingredients.some(x=>!Number.isFinite(x.quantity)||x.quantity<=0||x.unitPriceNgn<0)) throw new Error("Invalid ingredient quantity or price");
 const raw=input.ingredients.reduce((s,x)=>s+x.quantity*x.unitPriceNgn,0);
 const strategyFactor=Math.max(0,Math.min(0.2,input.stats.strategy/500));
 const strategySavingNgn=Math.round(raw*strategyFactor*100)/100;
 const spentNgn=Math.max(0,Math.round((raw-strategySavingNgn)*100)/100);
 const disasterChancePercent=Math.max(0,Math.min(100,input.chaosBasePercent+input.stats.chaos*0.5));
 const disaster=random()*100<disasterChancePercent;
 const warnings:string[]=[];
 if(spentNgn>input.budgetRemainingNgn) warnings.push("This meal is over the remaining food budget.");
 if(disaster) warnings.push("A kitchen wahala happened; the admin should review the cooking result.");
 if(input.stats.temper>=70) warnings.push("High temper may cause a tense kitchen moment.");
 if(input.stats.charm>=70) warnings.push("Charm may soften housemates' reactions.");
 return {spentNgn,remainingNgn:Math.round((input.budgetRemainingNgn-spentNgn)*100)/100,strategySavingNgn,disaster,disasterChancePercent,warnings};
}
