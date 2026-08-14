export type Quadrant = "volatile-chop" | "fast-trend" | "quiet-chop" | "quiet-trend";

export type RefusalKind = "trending" | "too-small" | "warmup" | "exact-output" | "band-infeasible";

export type Status = "empty" | "pending" | "settled" | "cancelled";

export type BeatId = "gate" | "commit" | "wait" | "reveal" | "settle" | "campaign";

export type Fixture = {
  provenance: {
    kind: "shaped-from-spec" | "sepolia-recording";
    source: string;
    recordedAt: string;
    note: string;
  };
  chainId: number;
  hook: string | null;
  entropy: string | null;
  commit: {
    id: `0x${string}`;
    commitBlock: number;
    commitTx: `0x${string}`;
    beneficiary: `0x${string}`;
    amountInWei: string;
    zeroForOne: boolean;
    sqrtPriceCommit: string;
    targetBlock: number;
    window: number;
    grace: number;
    bandBps: number;
    premiumBps: number;
    k: number;
    status: Status;
  };
  gate: {
    sigmaBps: number;
    efficiency: number;
    deltaBps: number;
    deltaMinBps: number;
    feeBps: number;
    warmed: boolean;
    blocksObserved: number;
    epsMax: number;
    sigmaMinBps: number;
    kappa: number;
    lambda: number;
    z: number;
  };
  refusals: Array<{
    kind: RefusalKind;
    label: string;
    detail: string;
    sigmaBps: number;
    efficiency: number;
    deltaBps: number;
  }>;
  entropyTimeline: {
    readyBlock: number;
    value: string;
    slot: number;
  };
  settlement: {
    block: number;
    tx: `0x${string}`;
    settler: `0x${string}`;
    fillBpsFromCommit: number;
    amountOutWei: string;
    premiumWei: string;
    lpShareWei: string;
    settlerShareWei: string;
    delayBlocks: number;
    delaySeconds: number;
    botPushBps: number;
  };
  lp: {
    feeGrowth0Before: string;
    feeGrowth0After: string;
    feeGrowth1Before: string;
    feeGrowth1After: string;
    cumulativePremiumWei: string;
    swapsServed: number;
  };
  adversary: {
    unit: string;
    baselinePnl: number;
    asyncPnl: number;
    jitterPnl: number;
    asyncValidAfter: number;
    hit: { block: number; extract: number };
    misses: Array<{ block: number; unwindCost: number }>;
  };
};

export type ViewModel = {
  nowBlock: number;
  beat: BeatId;
  entropyExists: boolean;
  slot: number | null;
  slotReason: string | null;
  candidates: number[];
  revealed: boolean;
  settled: boolean;
  searcherJitterSlot: number | null;
  searcherAsyncValidAfter: number;
  fixture: Fixture;
};
