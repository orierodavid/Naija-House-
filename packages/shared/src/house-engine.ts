export type SeasonPhase = "setup" | "signups" | "live" | "finale" | "closed";
export type HousemateStatus = "active" | "evicted" | "removed";
export type EventVisibility = "admin_only" | "housemates" | "viewers" | "everyone";
export type RelationshipLabel = "rival" | "neutral" | "friend";

export interface EvictionPlanInput {
  season_weeks: number;
  housemates_start: number;
  finalists: number;
  hoh_per_week?: number;
}
export interface EvictionWeek {
  week: number;
  evictions: number;
  nominees: number;
  active_before: number;
  non_hoh_housemates: number;
  warning_more_than_three_evictions: boolean;
}
export interface EvictionPlan {
  weeks: EvictionWeek[];
  warnings: string[];
}
export function generateEvictionPlan(input: EvictionPlanInput): EvictionPlan {
  const { season_weeks: weeks, housemates_start: start, finalists, hoh_per_week = 1 } = input;
  if (!Number.isInteger(weeks) || weeks < 4) throw new Error("season_weeks must be an integer of at least 4");
  if (!Number.isInteger(start) || start < 2) throw new Error("housemates_start must be an integer of at least 2");
  if (!Number.isInteger(finalists) || finalists < 2 || finalists >= start) throw new Error("finalists must be at least 2 and fewer than housemates_start");
  if (hoh_per_week < 0 || hoh_per_week >= start) throw new Error("hoh_per_week is outside the valid range");

  const total = start - finalists;
  const slots = weeks - 2; // Week 1 is a no-eviction opener; final week is the finale.
  const base = Math.floor(total / slots);
  const remainder = total % slots;
  let evictedSoFar = 0;
  const result: EvictionWeek[] = [{ week: 1, evictions: 0, nominees: 0, active_before: start, non_hoh_housemates: Math.max(0, start - hoh_per_week), warning_more_than_three_evictions: false }];
  for (let week = 2; week < weeks; week++) {
    const slot = week - 2;
    const evictions = base + (slot >= slots - remainder ? 1 : 0);
    const activeBefore = start - evictedSoFar;
    const nonHoh = Math.max(0, activeBefore - hoh_per_week);
    const nominees = evictions === 0 ? 0 : evictions + 2;
    if (nominees > nonHoh) throw new Error(`Week ${week}: nominees (${nominees}) exceed non-HOH housemates (${nonHoh})`);
    result.push({ week, evictions, nominees, active_before: activeBefore, non_hoh_housemates: nonHoh, warning_more_than_three_evictions: evictions > 3 });
    evictedSoFar += evictions;
  }
  result.push({ week: weeks, evictions: 0, nominees: 0, active_before: finalists, non_hoh_housemates: Math.max(0, finalists - hoh_per_week), warning_more_than_three_evictions: false });
  if (evictedSoFar !== total) throw new Error("Eviction plan does not reach configured finalist count");
  return { weeks: result, warnings: result.filter(w => w.warning_more_than_three_evictions).map(w => `Week ${w.week} has ${w.evictions} evictions; review because it exceeds three.`) };
}
export function relationshipLabel(score: number): RelationshipLabel {
  if (score >= 25) return "friend";
  if (score <= -25) return "rival";
  return "neutral";
}
export const DEFAULT_SCORE_BOUNDS = { mood: { min: 0, max: 100, initial: 50 }, relationship: { min: -100, max: 100, initial: 0 } } as const;
