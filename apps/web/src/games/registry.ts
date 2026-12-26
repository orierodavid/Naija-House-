import asoEbi from "./aso-ebi-pattern-match";
import danfo from "./danfo-bus-stop-memory";
import generator from "./generator-switch-puzzle";
import jollof from "./jollof-ingredient-order";
import keke from "./keke-route-puzzle";
import lagosTraffic from "./lagos-traffic-recall";
import marketMaths from "./market-basket-maths";
import marketSort from "./market-stall-sort";
import naijaPrice from "./naija-price-check";
import spotDifference from "./naija-spot-the-difference";
import trivia from "./nigerian-life-trivia";
import partyPrep from "./party-preparation-rush";
import queue from "./quick-queue-challenge";
import speedTap from "./speed-tap";
import suya from "./suya-stick-sequence";
import type { GameDefinition } from "./types";

export const GAME_DEFINITIONS: readonly GameDefinition[] = [
  danfo, marketMaths, spotDifference, speedTap, suya, jollof, trivia,
  marketSort, lagosTraffic, asoEbi, generator, naijaPrice, keke, queue, partyPrep
];

export function findGameDefinition(slug: string): GameDefinition | undefined {
  return GAME_DEFINITIONS.find((game) => game.slugs.includes(slug));
}
