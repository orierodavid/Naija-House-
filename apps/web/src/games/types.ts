export type GameEngineKey =
  | "memory" | "quick-maths" | "spot-difference" | "speed-tap"
  | "sequence" | "trivia" | "sorting" | "pattern" | "pattern-match"
  | "logic-grid" | "price-check" | "route-planning" | "queue-logic"
  | "prioritisation";

export interface GameDefinition {
  id: string;
  title: string;
  engineKey: GameEngineKey;
  slugs: readonly string[];
  description: string;
}

export type GameAnswers = Record<string, unknown>;

export interface GameStartPayload {
  attemptId: string;
  challenge: Readonly<Record<string, unknown>>;
  serverStartedAt: string;
  attemptStatus: "started" | "submitted" | "absent" | "invalid";
  serverDeadline: string;
}

export interface GameSubmissionResult {
  status: "submitted" | "invalid" | "absent";
  score: number;
  elapsed_ms: number;
}

export interface TimedActionResult {
  signal_index: number;
  latency_ms: number;
  received_at?: string;
}

export interface GamePlayerProps {
  game: {
    slug: string;
    title: string;
    engineKey: GameEngineKey;
    instructions: string;
    durationSeconds: number;
  };
  onStartAttempt: () => Promise<GameStartPayload>;
  onSubmitAttempt: (attemptId: string, answers: GameAnswers) => Promise<GameSubmissionResult>;
  onRecordAction?: (attemptId: string, clientActionId: string) => Promise<TimedActionResult>;
}
