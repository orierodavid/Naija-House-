import {describe,it,expect} from "vitest";
import {validateRoleAssignments} from "./types";
describe("role assignment constraints",()=>{it("warns when fewer housemates than roles",()=>expect(validateRoleAssignments([],["a","b"]).requiresAdmin).toBe(true));it("rejects double roles",()=>expect(()=>validateRoleAssignments([{role:"cook",housemateUserId:"a",method:"hoh"},{role:"cleaner",housemateUserId:"a",method:"random"}],["a"])).toThrow());});
