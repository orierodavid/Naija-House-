import { describe, expect, it } from "vitest";
import { GAME_LIBRARY, MIN_GAMES_FOR_SEASON, assertGamePoolSize, nextGamePhase, assertSubmissionShape } from "../../packages/shared/src/games/catalog";

describe("Stage 5 game catalogue", () => {
  it("contains at least the 18 entries required for an eight-week season", () => {
    expect(GAME_LIBRARY.length).toBeGreaterThanOrEqual(MIN_GAMES_FOR_SEASON(8));
    expect(new Set(GAME_LIBRARY.map(g => g.slug)).size).toBe(GAME_LIBRARY.length);
    expect(new Set(GAME_LIBRARY.map(g => `${g.engineKey}:${g.contentSet}`)).size).toBe(GAME_LIBRARY.length);
  });
  it("requires 2 x season weeks + 2 enabled games", () => {
    expect(MIN_GAMES_FOR_SEASON(4)).toBe(10);
    expect(MIN_GAMES_FOR_SEASON(8)).toBe(18);
    expect(() => assertGamePoolSize(17, 8)).toThrow(/at least 18/);
    expect(() => assertGamePoolSize(18, 8)).not.toThrow();
  });
  it("uses the setup, play, score, result lifecycle", () => {
    expect(nextGamePhase("setup", {type:"START"})).toBe("play");
    expect(nextGamePhase("play", {type:"SUBMIT"})).toBe("score");
    expect(nextGamePhase("score", {type:"SHOW_RESULT"})).toBe("result");
    expect(() => nextGamePhase("result", {type:"START"})).toThrow();
  });
  it("rejects non-object or oversized submissions", () => {
    expect(() => assertSubmissionShape([])).toThrow();
    expect(() => assertSubmissionShape({answers:"ok"})).not.toThrow();
    expect(() => assertSubmissionShape({data:"x".repeat(17000)})).toThrow();
  });
});
