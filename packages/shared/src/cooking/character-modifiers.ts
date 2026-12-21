import type { CharacterStats } from "./types";
export function cookingModifiers(stats:CharacterStats,baseChaosPercent:number) {
 return {
  strategyBudgetDiscountPercent:Math.min(20,Math.max(0,stats.strategy/5)),
  chaosDisasterPercent:Math.min(100,Math.max(0,baseChaosPercent+stats.chaos/2)),
  temperConflictRisk:Math.min(100,Math.max(0,stats.temper)),
  charmReactionSoftening:Math.min(100,Math.max(0,stats.charm))
 };
}
