import { createPublicClient, decodeEventLog, http, isHex, parseAbiItem } from "viem";
import { sepolia } from "viem/chains";
import { entropyAbi, jitterAbi } from "@/lib/abi";
import { derive } from "@/lib/derive";
import type { Fixture, Status, ViewModel } from "@/types";

const STATUS: Status[] = ["empty", "pending", "settled", "cancelled"];

export type LiveConfig = {
  rpc: string;
  hook: `0x${string}`;
  entropy?: `0x${string}`;
};

export function liveConfig(): LiveConfig | null {
  const rpc = import.meta.env.VITE_SEPOLIA_RPC;
  const hook = import.meta.env.VITE_HOOK_ADDRESS;
  const entropy = import.meta.env.VITE_ENTROPY_ADDRESS;
  if (!rpc || !hook) return null;
  if (!isHex(hook) || hook.length !== 42) return null;
  return {
    rpc,
    hook,
    entropy: entropy && isHex(entropy) && entropy.length === 42 ? entropy : undefined,
  };
}

export function explorerBase(): string {
  return import.meta.env.VITE_EXPLORER ?? "https://sepolia.etherscan.io";
}

export async function loadCommit(id: string, fallback: Fixture): Promise<ViewModel> {
  const cfg = liveConfig();
  if (!cfg) {
    throw new Error("Live mode needs VITE_SEPOLIA_RPC and VITE_HOOK_ADDRESS.");
  }
  if (!isHex(id) || id.length !== 66) {
    throw new Error("Commit id must be a 32-byte hex string.");
  }

  const client = createPublicClient({ chain: sepolia, transport: http(cfg.rpc) });
  const nowBlock = Number(await client.getBlockNumber());

  const row = await client.readContract({
    address: cfg.hook,
    abi: jitterAbi,
    functionName: "commits",
    args: [id],
  });

  const [
    key,
    beneficiary,
    ,
    zeroForOne,
    amountIn,
    sqrtPriceCommit,
    targetBlock,
    window,
    grace,
    bandBps,
    premiumBps,
    statusRaw,
  ] = row;

  if (statusRaw === 0 && targetBlock === 0n) {
    throw new Error("No commit at that id on this hook.");
  }

  let entropyAddr = cfg.entropy;
  if (!entropyAddr) {
    entropyAddr = await client.readContract({ address: cfg.hook, abi: jitterAbi, functionName: "entropy" });
  }

  const ready = await client.readContract({
    address: entropyAddr,
    abi: entropyAbi,
    functionName: "ready",
    args: [id],
  });

  let slot: bigint | null = null;
  let entropyValue = "0x0";
  if (ready) {
    slot = await client.readContract({
      address: cfg.hook,
      abi: jitterAbi,
      functionName: "executionSlot",
      args: [id],
    });
    const value = await client.readContract({
      address: entropyAddr,
      abi: entropyAbi,
      functionName: "value",
      args: [id],
    });
    entropyValue = `0x${value.toString(16).padStart(64, "0")}`;
  }

  const k = await client.readContract({ address: cfg.hook, abi: jitterAbi, functionName: "K" });

  const committedLogs = await client.getLogs({
    address: cfg.hook,
    event: parseAbiItem(
      "event Committed(bytes32 indexed id, bytes32 indexed poolId, address indexed beneficiary, uint256 amountIn, uint256 targetBlock)",
    ),
    args: { id },
    fromBlock: targetBlock > 5000n ? targetBlock - 16n : 0n,
    toBlock: targetBlock,
  });

  let commitBlock = Number(targetBlock) - Number(k);
  let commitTx = fallback.commit.commitTx;
  let poolId: `0x${string}` | null = null;
  if (committedLogs[0]) {
    commitBlock = Number(committedLogs[0].blockNumber);
    commitTx = committedLogs[0].transactionHash;
    const decoded = decodeEventLog({
      abi: jitterAbi,
      data: committedLogs[0].data,
      topics: committedLogs[0].topics,
    });
    if (decoded.eventName === "Committed") poolId = decoded.args.poolId;
  }

  let sigmaBps = fallback.gate.sigmaBps;
  let efficiency = fallback.gate.efficiency;
  let warmed = fallback.gate.warmed;
  let blocksObserved = fallback.gate.blocksObserved;
  if (poolId) {
    const obs = await client.readContract({
      address: cfg.hook,
      abi: jitterAbi,
      functionName: "observation",
      args: [poolId],
    });
    warmed = obs[0];
    sigmaBps = Number(obs[1]);
    efficiency = Number(obs[2]) / 1e18;
    blocksObserved = Number(obs[3]);
  }

  const settledLogs = await client.getLogs({
    address: cfg.hook,
    event: parseAbiItem(
      "event Settled(bytes32 indexed id, address indexed settler, address indexed beneficiary, uint256 amountOut)",
    ),
    args: { id },
    fromBlock: targetBlock,
    toBlock: "latest",
  });

  const settleLog = settledLogs[0];
  const status = STATUS[statusRaw] ?? "pending";
  const readyBlock = Number(targetBlock) + 1;
  const derivedSlot = slot != null ? Number(slot) : readyBlock + 2;

  const fixture: Fixture = {
    ...fallback,
    provenance: {
      kind: "sepolia-recording",
      source: `commits[${id}] + blockhash + Committed/Settled`,
      recordedAt: new Date().toISOString(),
      note: "Read live from chain. Fields the hook does not store (gate δ, adversary P&L) stay as the fixture overlay and are marked.",
    },
    chainId: sepolia.id,
    hook: cfg.hook,
    entropy: entropyAddr,
    commit: {
      id,
      commitBlock,
      commitTx,
      beneficiary,
      amountInWei: amountIn.toString(),
      zeroForOne,
      sqrtPriceCommit: sqrtPriceCommit.toString(),
      targetBlock: Number(targetBlock),
      window: Number(window),
      grace: Number(grace),
      bandBps: Number(bandBps),
      premiumBps: Number(premiumBps),
      k: Number(k),
      status,
    },
    gate: {
      ...fallback.gate,
      sigmaBps,
      efficiency,
      warmed,
      blocksObserved,
      feeBps: Number(key.fee) / 100,
    },
    entropyTimeline: {
      readyBlock,
      value: entropyValue,
      slot: derivedSlot,
    },
    settlement: settleLog
      ? {
          ...fallback.settlement,
          block: Number(settleLog.blockNumber),
          tx: settleLog.transactionHash,
          settler: settleLog.args.settler ?? fallback.settlement.settler,
          delayBlocks: Number(settleLog.blockNumber) - commitBlock,
          delaySeconds: (Number(settleLog.blockNumber) - commitBlock) * 12,
        }
      : fallback.settlement,
  };

  return derive(fixture, nowBlock);
}
