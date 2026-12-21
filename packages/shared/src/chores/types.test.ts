import {describe,it,expect} from "vitest";
import {canChooseCook,cookSelectionSecondsRemaining,validateRoleAssignments} from "./types";

describe("role assignment constraints",()=>{
 it("warns when fewer housemates than roles",()=>expect(validateRoleAssignments([],[ "a","b" ]).requiresAdmin).toBe(true));
 it("rejects double roles",()=>expect(()=>validateRoleAssignments([{role:"cook",housemateUserId:"a",method:"hoh"},{role:"cleaner",housemateUserId:"a",method:"random"}],["a"])).toThrow());
});

describe("five-minute HOH cook selection",()=>{
 const deadline="2026-12-21T12:05:00.000Z";
 const pending={seasonId:"season",weekNumber:1,hohUserId:"hoh",openedAt:"2026-12-21T12:00:00.000Z",closesAt:deadline,status:"pending" as const};
 it("starts with 300 seconds remaining",()=>expect(cookSelectionSecondsRemaining(deadline,Date.parse("2026-12-21T12:00:00.000Z"))).toBe(300));
 it("allows only the HOH to choose before expiry",()=>{
  expect(canChooseCook(pending,"hoh",Date.parse("2026-12-21T12:04:59.000Z"))).toBe(true);
  expect(canChooseCook(pending,"viewer",Date.parse("2026-12-21T12:04:59.000Z"))).toBe(false);
 });
 it("closes at the exact deadline",()=>expect(canChooseCook(pending,"hoh",Date.parse(deadline))).toBe(false));
 it("does not allow a choice after a final assignment",()=>expect(canChooseCook({...pending,status:"randomized"},"hoh",Date.parse("2026-12-21T12:01:00.000Z"))).toBe(false));
 it("rejects an invalid deadline",()=>expect(()=>cookSelectionSecondsRemaining("not-a-date",0)).toThrow());
});
