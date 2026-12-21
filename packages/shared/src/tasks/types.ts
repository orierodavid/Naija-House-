export type TaskResult = "pending" | "completed" | "missed" | "rejected";
export type TaskReleaseDay = "wednesday" | "thursday";
export interface TaskDefinition {
  slug: string;
  title: string;
  instructions: string;
  category: "chores" | "house" | "creative" | "wellbeing" | "puzzle";
  houseBubbleSafe: true;
  houseCredReward: number;
}
export interface TaskAssignment {
  id: string;
  seasonId: string;
  weekNumber: number;
  housemateUserId: string;
  taskId: string;
  releaseDay: string;
  assignment: Readonly<Record<string, unknown>>;
  deadlineAt: string;
  submission: Readonly<Record<string, unknown>> | null;
  submittedAt: string | null;
  result: TaskResult;
  resultNote: string | null;
}
export interface WagerEntry {
  userId: string;
  choice: "entered" | "skipped";
}
export type WagerPerk =
  | { type: "cosmetic"; value: string }
  | { type: "chore_swap"; value: string }
  | { type: "chore_role"; value: "cleaner" | "shopper" | "waste manager" };
