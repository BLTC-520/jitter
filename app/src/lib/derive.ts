import type { BeatId, Fixture, ViewModel } from "@/types";
import { blocksAway, fmtBlock } from "@/lib/format";

export const BEATS: Array<{ id: BeatId; label: string; blockOf: (f: Fixture) => number }> = [
  { id: "gate", label: "Gate", blockOf: (f) => f.commit.commitBlock - 1 },
  { id: "commit", label: "Commit", blockOf: (f) => f.commit.commitBlock },
  { id: "wait", label: "Still empty", blockOf: (f) => f.commit.commitBlock + 1 },
  { id: "reveal", label: "Reveal", blockOf: (f) => f.entropyTimeline.readyBlock },
  { id: "settle", label: "Settle", blockOf: (f) => f.settlement.block },
  { id: "campaign", label: "Campaign", blockOf: (f) => f.settlement.block },
];

export function candidatesOf(f: Fixture): number[] {
  const start = f.commit.targetBlock + 1;
  return Array.from({ length: f.commit.window }, (_, i) => start + i);
}

export function entropyExistsAt(f: Fixture, nowBlock: number): boolean {
  return nowBlock >= f.entropyTimeline.readyBlock;
}

export function slotReason(f: Fixture, nowBlock: number): string | null {
  const ready = f.entropyTimeline.readyBlock;
  if (nowBlock >= ready) return null;
  if (nowBlock === f.commit.targetBlock) {
    return `blockhash(${fmtBlock(f.commit.targetBlock)}) is zero in the target block itself. Entropy exists at block ${fmtBlock(ready)}.`;
  }
  return `entropy does not exist until block ${fmtBlock(ready)} (${blocksAway(nowBlock, ready)}).`;
}

export function beatFromBlock(f: Fixture, nowBlock: number, forced?: BeatId): BeatId {
  if (forced) return forced;
  if (nowBlock < f.commit.commitBlock) return "gate";
  if (nowBlock < f.commit.commitBlock + 1) return "commit";
  if (nowBlock < f.entropyTimeline.readyBlock) return "wait";
  if (nowBlock < f.settlement.block) return "reveal";
  return "settle";
}

export function derive(f: Fixture, nowBlock: number, beat?: BeatId): ViewModel {
  const exists = entropyExistsAt(f, nowBlock);
  const slot = exists ? f.entropyTimeline.slot : null;
  const revealed = exists;
  const settled = nowBlock >= f.settlement.block;
  const resolvedBeat = beat ?? beatFromBlock(f, nowBlock);

  return {
    nowBlock,
    beat: resolvedBeat,
    entropyExists: exists,
    slot,
    slotReason: slotReason(f, nowBlock),
    candidates: candidatesOf(f),
    revealed,
    settled,
    searcherJitterSlot: exists ? f.entropyTimeline.slot : null,
    searcherAsyncValidAfter: f.adversary.asyncValidAfter,
    fixture: f,
  };
}

export function closedForms(f: Fixture) {
  const { k } = f.commit;
  const w = f.commit.window;
  return {
    window: `W = clamp(floor(upper), 4, 32)`,
    band: `b = z * sigma * sqrt(K + W - 1)`,
    premium: `p = lambda * sigma * sqrt(K + (W - 1)/2)`,
    deltaMin: `delta_min = 2f + (lambda * sigma / kappa) * sqrt(K + (W - 1)/2)`,
    plugged: `K=${k} W=${w} z=${f.gate.z} lambda=${f.gate.lambda} kappa=${f.gate.kappa}`,
  };
}
