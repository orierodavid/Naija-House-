import { RoleRoster } from "../../../components/chores/RoleRoster";
export default function ChoresPage(){return <main className="mx-auto w-full max-w-md space-y-4 p-4"><h1 className="text-2xl font-bold">House Chores</h1><RoleRoster assignments={[]} warning="Role assignments will appear when the weekly roster is published."/></main>}
