import type { Quadrant } from "@/types";

export function quadrant(sigmaBps: number, efficiency: number, sigmaSplit: number, epsMax: number): Quadrant {
  const volatile = sigmaBps >= sigmaSplit;
  const trend = efficiency >= epsMax;
  if (volatile && trend) return "fast-trend";
  if (volatile && !trend) return "volatile-chop";
  if (!volatile && trend) return "quiet-trend";
  return "quiet-chop";
}

export const QUADRANT_LABEL: Record<Quadrant, string> = {
  "volatile-chop": "volatile chop",
  "fast-trend": "fast trend",
  "quiet-chop": "quiet chop",
  "quiet-trend": "quiet trend",
};

/** Visual split for the 2x2. Contract σ_min is 1 bp (warmed floor). The map uses 4 bps so "quiet" is readable. */
export const SIGMA_SPLIT_BPS = 4;
