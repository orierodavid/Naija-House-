export type GameMode = "hoh" | "wager" | "hoh_tiebreaker" | "wager_tiebreaker";
export type GamePhase = "setup" | "play" | "score" | "result";
export type GameCategory = "memory" | "maths" | "observation" | "reaction" | "sequence" | "trivia" | "sorting" | "pattern" | "logic" | "price" | "route" | "prioritisation";

export interface GameDefinition {
  slug: string;
  engineKey: string;
  contentSet: string;
  title: string;
  category: GameCategory;
  rounds: number;
  durationSeconds: number;
  instructions: string;
}
export interface PublicGameChallenge {
  sessionId: string;
  gameSlug: string;
  phase: GamePhase;
  opensAt: string;
  closesAt: string;
  challenge: Readonly<Record<string, unknown>>;
}
export interface GameSubmission {
  sessionId: string;
  answers: Readonly<Record<string, unknown>>;
}
export interface ServerGameResult {
  score: number;
  elapsedMs: number;
  submittedAt: string;
}
export const GAME_LIBRARY: readonly GameDefinition[] = [
  {slug:"danfo-memory-01",engineKey:"memory",contentSet:"bus-stops-01",title:"Danfo Bus-Stop Memory",category:"memory",rounds:3,durationSeconds:180,instructions:"Remember the bus-stop calls in the right order."},
  {slug:"danfo-memory-02",engineKey:"memory",contentSet:"bus-stops-02",title:"Danfo Bus-Stop Memory: New Route",category:"memory",rounds:3,durationSeconds:180,instructions:"Recall a fresh route of bus-stop calls."},
  {slug:"market-maths-01",engineKey:"quick-maths",contentSet:"market-prices-01",title:"Market Basket Maths",category:"maths",rounds:8,durationSeconds:240,instructions:"Work out totals and change from market prices."},
  {slug:"market-maths-02",engineKey:"quick-maths",contentSet:"market-prices-02",title:"Market Basket Maths: Oja Edition",category:"maths",rounds:8,durationSeconds:240,instructions:"Solve a new set of market-price sums."},
  {slug:"spot-difference-01",engineKey:"spot-difference",contentSet:"compound-01",title:"Naija Spot the Difference",category:"observation",rounds:5,durationSeconds:240,instructions:"Find the changes between two house scenes."},
  {slug:"spot-difference-02",engineKey:"spot-difference",contentSet:"compound-02",title:"Naija Spot the Difference: Street Edition",category:"observation",rounds:5,durationSeconds:240,instructions:"Spot what changed in a busy street scene."},
  {slug:"speed-tap-01",engineKey:"speed-tap",contentSet:"lagos-signals-01",title:"Speed Tap: Lagos Signals",category:"reaction",rounds:1,durationSeconds:30,instructions:"Tap only when the correct signal appears."},
  {slug:"speed-tap-02",engineKey:"speed-tap",contentSet:"lagos-signals-02",title:"Speed Tap: Market Bells",category:"reaction",rounds:1,durationSeconds:30,instructions:"React to the right market bell; avoid decoys."},
  {slug:"suya-sequence-01",engineKey:"sequence",contentSet:"suya-sticks-01",title:"Suya Stick Sequence",category:"sequence",rounds:6,durationSeconds:180,instructions:"Repeat the suya-stick colour and order pattern."},
  {slug:"suya-sequence-02",engineKey:"sequence",contentSet:"suya-sticks-02",title:"Suya Stick Sequence: Party Pack",category:"sequence",rounds:6,durationSeconds:180,instructions:"Complete a different party-pack sequence."},
  {slug:"jollof-order-01",engineKey:"memory",contentSet:"jollof-ingredients-01",title:"Jollof Ingredient Order",category:"memory",rounds:5,durationSeconds:180,instructions:"Put the cooking steps in the shown order."},
  {slug:"jollof-order-02",engineKey:"memory",contentSet:"jollof-ingredients-02",title:"Jollof Ingredient Order: Home Edition",category:"memory",rounds:5,durationSeconds:180,instructions:"Recall a second set of jollof preparation steps."},
  {slug:"naija-trivia-01",engineKey:"trivia",contentSet:"everyday-life-01",title:"Nigerian Life Trivia",category:"trivia",rounds:10,durationSeconds:240,instructions:"Answer questions about everyday Nigerian life."},
  {slug:"naija-trivia-02",engineKey:"trivia",contentSet:"everyday-life-02",title:"Nigerian Life Trivia: Gist Edition",category:"trivia",rounds:10,durationSeconds:240,instructions:"Try a fresh set of everyday-life questions."},
  {slug:"market-sort-01",engineKey:"sorting",contentSet:"market-stalls-01",title:"Market Stall Sort",category:"sorting",rounds:8,durationSeconds:180,instructions:"Sort items into the correct market stalls."},
  {slug:"market-sort-02",engineKey:"sorting",contentSet:"market-stalls-02",title:"Market Stall Sort: Fresh Goods",category:"sorting",rounds:8,durationSeconds:180,instructions:"Sort a new batch of market goods."},
  {slug:"traffic-pattern-01",engineKey:"pattern",contentSet:"lagos-traffic-01",title:"Lagos Traffic Recall",category:"pattern",rounds:6,durationSeconds:180,instructions:"Complete the repeating traffic-light pattern."},
  {slug:"traffic-pattern-02",engineKey:"pattern",contentSet:"lagos-traffic-02",title:"Lagos Traffic Recall: Junctions",category:"pattern",rounds:6,durationSeconds:180,instructions:"Solve a fresh sequence of junction patterns."},
  {slug:"aso-ebi-pattern-01",engineKey:"pattern-match",contentSet:"aso-ebi-sets-01",title:"Aso-Ebi Pattern Match",category:"pattern",rounds:6,durationSeconds:180,instructions:"Continue the Aso-Ebi colour pattern."},
  {slug:"generator-switch-01",engineKey:"logic-grid",contentSet:"generator-circuit-01",title:"Generator Switch Puzzle",category:"logic",rounds:5,durationSeconds:180,instructions:"Put the generator startup steps in a safe order."},
  {slug:"naija-price-check-01",engineKey:"price-check",contentSet:"naija-staples-01",title:"Naija Price Check",category:"price",rounds:8,durationSeconds:240,instructions:"Compare everyday market prices and totals."},
  {slug:"keke-route-01",engineKey:"route-planning",contentSet:"lagos-keke-routes-01",title:"Keke Route Puzzle",category:"route",rounds:5,durationSeconds:240,instructions:"Find a valid route through familiar stops."},
  {slug:"quick-queue-01",engineKey:"queue-logic",contentSet:"market-queue-01",title:"Quick Queue Challenge",category:"logic",rounds:6,durationSeconds:180,instructions:"Put the market queue in the correct order."},
  {slug:"party-prep-01",engineKey:"prioritisation",contentSet:"owambe-prep-01",title:"Party Preparation Rush",category:"prioritisation",rounds:6,durationSeconds:240,instructions:"Prioritise the party prep tasks in the right order."}
] as const;

export const MIN_GAMES_FOR_SEASON = (seasonWeeks: number): number => {
  if (!Number.isInteger(seasonWeeks) || seasonWeeks < 4) throw new Error("Season must be at least four weeks.");
  return 2 * seasonWeeks + 2;
};
export function assertGamePoolSize(enabledGameCount: number, seasonWeeks: number): void {
  const minimum = MIN_GAMES_FOR_SEASON(seasonWeeks);
  if (enabledGameCount < minimum) throw new Error(`This season needs at least ${minimum} enabled game entries; only ${enabledGameCount} are available.`);
}
export type GameAction = { type: "START" } | { type: "SUBMIT" } | { type: "SHOW_RESULT" } | { type: "RESET" };
export function nextGamePhase(current: GamePhase, action: GameAction): GamePhase {
  if (action.type === "RESET") return "setup";
  const transitions: Record<GamePhase, Partial<Record<GameAction["type"], GamePhase>>> = {
    setup: { START: "play" }, play: { SUBMIT: "score" }, score: { SHOW_RESULT: "result" }, result: {}
  };
  const next = transitions[current][action.type];
  if (!next) throw new Error(`Invalid game transition: ${current} -> ${action.type}`);
  return next;
}
export function assertSubmissionShape(value: unknown): asserts value is Record<string, unknown> {
  if (!value || typeof value !== "object" || Array.isArray(value)) throw new Error("Answers must be an object.");
  if (JSON.stringify(value).length > 16_384) throw new Error("Submission is too large.");
}
