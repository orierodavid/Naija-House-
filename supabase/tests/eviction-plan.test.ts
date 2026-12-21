import { describe, expect, it } from "vitest";
import { generateEvictionPlan, relationshipLabel } from "../../packages/shared/src/house-engine";

describe("eviction plan", () => {
  it.each([
    [4, [0,5,5,0]],
    [6, [0,2,2,3,3,0]],
    [8, [0,1,1,2,2,2,2,0]],
    [10,[0,1,1,1,1,1,1,2,2,0]],
    [7, [0,2,2,2,2,2,0]]
  ])("%i-week plan reaches five finalists", (weeks, expected) => {
    const plan = generateEvictionPlan({ season_weeks: weeks, housemates_start: 15, finalists: 5 });
    expect(plan.weeks.map(w => w.evictions)).toEqual(expected);
    expect(plan.weeks.reduce((sum,w)=>sum+w.evictions,0)).toBe(10);
    for (const week of plan.weeks) expect(week.nominees).toBeLessThanOrEqual(week.non_hoh_housemates);
  });
  it("warns when any week exceeds three evictions", () => {
    const plan = generateEvictionPlan({ season_weeks: 4, housemates_start: 15, finalists: 3 });
    expect(plan.warnings.length).toBeGreaterThan(0);
  });
  it("rejects impossible nominee counts", () => {
    expect(() => generateEvictionPlan({ season_weeks: 4, housemates_start: 8, finalists: 2 })).toThrow(/nominees/);
  });
});
describe("relationship labels", () => {
  it("uses the approved directional score thresholds", () => {
    expect(relationshipLabel(25)).toBe("friend");
    expect(relationshipLabel(-25)).toBe("rival");
    expect(relationshipLabel(24)).toBe("neutral");
    expect(relationshipLabel(-24)).toBe("neutral");
  });
});
