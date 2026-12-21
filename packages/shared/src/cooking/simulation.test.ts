import { describe,it,expect } from "vitest";
import { simulateCooking } from "./simulation";
const base={dishName:"Jollof rice",portions:5,budgetRemainingNgn:10000,ingredients:[{pantryItemId:"rice",quantity:2,name:"Rice",unit:"kg",unitPriceNgn:2000,lineTotalNgn:4000}],stats:{strategy:50,chaos:0,temper:20,charm:30},chaosBasePercent:0};
describe("cooking simulation",()=>{
 it("applies strategy as a budget saving",()=>expect(simulateCooking(base,()=>0.99).spentNgn).toBe(3600));
 it("never hides overspend",()=>expect(simulateCooking({...base,budgetRemainingNgn:100},()=>0.99).warnings).toContain("This meal is over the remaining food budget."));
 it("applies chaos disaster chance",()=>expect(simulateCooking({...base,stats:{...base.stats,chaos:100},chaosBasePercent:10},()=>0).disaster).toBe(true));
 it("rejects invalid quantities",()=>expect(()=>simulateCooking({...base,ingredients:[{...base.ingredients[0],quantity:0}]})).toThrow());
});
