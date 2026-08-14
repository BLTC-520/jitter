import { fmtBlock, fmtSigned } from "@/lib/format";
import { useSession } from "@/state/session";

export function Adversary() {
  const { vm } = useSession();
  const show = vm.beat === "campaign" || vm.beat === "settle" || (vm.settled && vm.beat !== "gate");
  const a = vm.fixture.adversary;
  const max = Math.max(a.baselinePnl, a.asyncPnl, Math.abs(a.jitterPnl), 1);

  return (
    <section className="panel p-4 md:p-5" data-testid="adversary">
      <h2 className="font-display text-3xl font-semibold tracking-[-0.03em]">Adversary</h2>
      <p className="mt-1 max-w-[60ch] text-[14px] leading-snug text-ink">
        One attacker, three pools, one victim size. P&L crosses zero once, between AsyncSwap and Jitter.
      </p>

      {!show ? (
        <p className="mt-6 font-mono text-[13px] text-mute">Campaign numbers stay covered until settlement.</p>
      ) : (
        <div className="mt-6 grid gap-8 lg:grid-cols-12">
          <div className="grid grid-cols-3 gap-3 lg:col-span-6">
            <Col name="Baseline" value={a.baselinePnl} max={max} testId="pnl-baseline" />
            <Col name="AsyncSwap" value={a.asyncPnl} max={max} testId="pnl-async" />
            <Col name="Jitter" value={a.jitterPnl} max={max} testId="pnl-jitter" />
          </div>

          <div className="lg:col-span-6" data-testid="unwind-rows">
            <p className="font-mono text-[11px] uppercase tracking-[0.12em] text-mute">
              Jitter cost breakdown · 7 missed pre-positions
            </p>
            <ul className="mt-3">
              {[
                ...a.misses.map((m) => ({ block: m.block, kind: "unwind" as const, value: -m.unwindCost })),
                { block: a.hit.block, kind: "hit" as const, value: a.hit.extract },
              ]
                .sort((x, y) => x.block - y.block)
                .map((row) => (
                  <li
                    key={row.block}
                    className={`grid grid-cols-[1fr_auto] gap-3 border-b py-1.5 font-mono text-[12px] ${
                      row.kind === "hit" ? "border-ink" : "border-rule"
                    }`}
                  >
                    <span>
                      block {fmtBlock(row.block)} {row.kind}
                    </span>
                    <span className={`tabular-nums ${row.value < 0 ? "text-loss" : "text-pass"}`}>
                      {fmtSigned(row.value, 2)}
                    </span>
                  </li>
                ))}
              <li className="grid grid-cols-[1fr_auto] gap-3 py-2 font-mono text-[13px] font-medium">
                <span>net</span>
                <span className="tabular-nums text-loss">{fmtSigned(a.jitterPnl)}</span>
              </li>
            </ul>
            <p className="mt-3 font-mono text-[11px] text-mute">
              Unit: {a.unit}. Shape from SandwichComparison.t.sol. Replace when D8 records a live campaign.
            </p>
          </div>
        </div>
      )}
    </section>
  );
}

function Col({ name, value, max, testId }: { name: string; value: number; max: number; testId: string }) {
  const h = Math.max(6, (Math.abs(value) / max) * 88);
  const below = value < 0;
  return (
    <div data-testid={testId} className="flex flex-col items-stretch">
      <div className="relative h-52">
        <div className="absolute top-1/2 right-0 left-0 h-px bg-ink" />
        {below ? (
          <div className="absolute top-1/2 right-2 left-2 bg-loss" style={{ height: `${h}px` }} />
        ) : (
          <div className="absolute right-2 bottom-1/2 left-2 bg-ink" style={{ height: `${h}px` }} />
        )}
      </div>
      <p className="mt-2 font-mono text-[11px] uppercase tracking-[0.12em]">{name}</p>
      <p className={`font-display text-2xl font-semibold tabular-nums ${below ? "text-loss" : "text-ink"}`}>
        {fmtSigned(value)}
      </p>
    </div>
  );
}
