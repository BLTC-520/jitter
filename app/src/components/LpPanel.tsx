import { fmtWeiEth } from "@/lib/format";
import { useSession } from "@/state/session";

export function LpPanel() {
  const { vm } = useSession();
  const ready = vm.settled;
  const lp = vm.fixture.lp;

  return (
    <section className="panel flex flex-col gap-5 p-4 md:p-5" data-testid="lp">
      <h2 className="font-display text-3xl font-semibold tracking-[-0.03em]">In-range LPs</h2>

      {!ready ? (
        <p className="font-mono text-[13px] text-mute">Donate has not fired. Fee growth is unchanged.</p>
      ) : (
        <>
          <div className="grid grid-cols-2 gap-px bg-rule">
            <Growth side="token0" before={lp.feeGrowth0Before} after={lp.feeGrowth0After} />
            <Growth side="token1" before={lp.feeGrowth1Before} after={lp.feeGrowth1After} />
          </div>
          <dl className="grid grid-cols-2 gap-4">
            <div>
              <dt className="font-mono text-[11px] uppercase tracking-[0.12em] text-mute">cumulative premium</dt>
              <dd className="font-display text-3xl font-semibold tabular-nums leading-none">
                {fmtWeiEth(lp.cumulativePremiumWei, 4)}
              </dd>
            </div>
            <div>
              <dt className="font-mono text-[11px] uppercase tracking-[0.12em] text-mute">swaps served</dt>
              <dd className="font-display text-3xl font-semibold tabular-nums leading-none">{lp.swapsServed}</dd>
            </div>
          </dl>
        </>
      )}

      <p className="border-t border-rule pt-3 font-mono text-[12px] leading-relaxed text-mute">
        LP profitability is unproven (claim C8). This panel shows the donate in the same transaction as settle. No
        APR, no projected return.
      </p>
    </section>
  );
}

function Growth({ side, before, after }: { side: string; before: string; after: string }) {
  const moved = BigInt(after) > BigInt(before);
  return (
    <div className="bg-panel p-3">
      <p className="font-mono text-[11px] uppercase tracking-[0.12em] text-mute">feeGrowthGlobal {side}</p>
      <p className="mt-2 font-mono text-[12px] tabular-nums text-mute">before {compact(before)}</p>
      <p className={`mt-1 font-mono text-[12px] tabular-nums ${moved ? "text-pass" : "text-ink"}`}>
        after {compact(after)}
      </p>
    </div>
  );
}

function compact(v: string): string {
  const n = BigInt(v);
  if (n === 0n) return "0";
  const s = n.toString();
  if (s.length <= 4) return s;
  return `${s[0]}.${s.slice(1, 3)}e${s.length - 1}`;
}
