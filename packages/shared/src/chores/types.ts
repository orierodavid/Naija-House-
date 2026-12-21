export type HouseRole="cook"|"cleaner"|"shopper"|"waste_manager";
export type ChoreStatus="assigned"|"completed"|"skipped"|"excused";
export type ChoreAssignment={id:string;seasonId:string;weekNumber:number;housemateUserId:string;role:HouseRole;choreDate:string;choreKey:string;status:ChoreStatus;excuseReason?:string|null};
export type RoleAssignment={role:HouseRole;housemateUserId:string;method:"hoh"|"wager"|"random"|"admin";reason?:string|null};
export function validateRoleAssignments(assignments:RoleAssignment[],activeHousemateIds:string[]) {
 const seen=new Set<string>(); const roles=new Set<string>();
 for(const a of assignments){if(!activeHousemateIds.includes(a.housemateUserId))throw new Error("Only active housemates can hold roles");if(seen.has(a.housemateUserId))throw new Error("A housemate cannot hold two roles in one week");if(roles.has(a.role))throw new Error("A role can only be assigned once");seen.add(a.housemateUserId);roles.add(a.role);}
 return {complete:roles.size===4,requiresAdmin:activeHousemateIds.length<4,warning:activeHousemateIds.length<4?"Fewer active housemates than roles. Admin decision required.":null};
}
