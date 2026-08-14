export function fmtBlock(n: number | null | undefined): string {
  if (n == null) return "";
  return n.toLocaleString("en-US");
}

export function fmtBps(n: number, digits = 0): string {
  return `${n.toFixed(digits)} bps`;
}

export function fmtEff(n: number): string {
  return n.toFixed(2);
}

export function fmtAddr(addr: string): string {
  if (addr.length < 12) return addr;
  return `${addr.slice(0, 6)}…${addr.slice(-4)}`;
}

export function fmtWeiEth(wei: string, digits = 4): string {
  const v = BigInt(wei);
  const whole = v / 10n ** 18n;
  const frac = v % 10n ** 18n;
  const fracStr = frac.toString().padStart(18, "0").slice(0, digits);
  return `${whole.toString()}.${fracStr}`;
}

export function fmtSigned(n: number, digits = 1): string {
  const abs = Math.abs(n).toFixed(digits);
  if (n > 0) return `+${abs}`;
  if (n < 0) return `-${abs}`;
  return abs;
}

export function blocksAway(from: number, to: number): string {
  const d = to - from;
  if (d <= 0) return "now";
  if (d === 1) return "1 block away";
  return `${d} blocks away`;
}

export function explorerTx(base: string, tx: string): string {
  return `${base.replace(/\/$/, "")}/tx/${tx}`;
}

export function explorerBlock(base: string, block: number): string {
  return `${base.replace(/\/$/, "")}/block/${block}`;
}
