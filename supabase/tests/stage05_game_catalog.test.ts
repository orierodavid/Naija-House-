import { describe, expect, it } from "vitest";
import { GAME_LIBRARY, MIN_GAMES_FOR_SEASON, assertGamePoolSize, nextGamePhase, assertSubmissionShape } from "../../packages/shared/src/games/catalog";
import { createGameRuntime, startGameRuntime, recordGameAnswer, prepareGameSubmission, markGameSubmitted, showGameResult, toGameViewModel } from "../../packages/shared/src/games/runtime";

describe("Stage 5 game catalogue", () => {
  it("contains 15 distinct game concepts and enough entries for the default season", () => {
    expect(GAME_LIBRARY.length).toBeGreaterThanOrEqual(MIN_GAMES_FOR_SEASON(8));
    expect(new Set(GAME_LIBRARY.map(g => g.slug)).size).toBe(GAME_LIBRARY.length);
    expect(new Set(GAME_LIBRARY.map(g => g.slug.replace(/-\\d+$/, ""))).size).toBeGreaterThanOrEqual(15);
    expect(new Set(GAME_LIBRARY.map(g => `${g.engineKey}:${g.contentSet}`)).size).toBe(GAME_LIBRARY.length);
    expect(GAME_LIBRARY.every(g => g.durationSeconds <= 240)).toBe(true);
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
  it("keeps the client runtime answer-only and follows the common flow", () => {
    let state=createGameRuntime();
    state=startGameRuntime(state,"2026-12-21T16:30:00.000Z");
    state=recordGameAnswer(state,"q1",42);
    expect(prepareGameSubmission(state)).toEqual({q1:42});
    state=markGameSubmitted(state);
    state=showGameResult(state);
    expect(state.phase).toBe("result");
  });
  it("creates a lightweight renderer model from game data", () => {
    const model=toGameViewModel("Market Basket Maths","Calculate the total.",{questions:[{id:"q1",prompt:"How much?"}]});
    expect(model.promptBlocks[0].id).toBe("q1");
  });
});
