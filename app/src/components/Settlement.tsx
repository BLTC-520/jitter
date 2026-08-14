import { ArrowSquareOut } from "@phosphor-icons/react";
import { explorerBlock, explorerTx, fmtAddr, fmtBlock, fmtWeiEth } from "@/lib/format";
import { explorerBase } from "@/lib/chain";
import { useSession } from "@/state/session";

export function Settlement() {
  const { vm } = useSession();
  const s = vm.fixture.settlement;
  const c = vm.fixture.commit;
  const ready = vm.settled;
  const base = explorerBase();
  const premium = BigInt(s.premiumWei);
  const lp = BigInt(s.lpShareWei);
  const lpPct = premium === 0n ? 80 : Number((lp * 100n) / premium);

  return (
    <section className="panel flex flex-col gap-5 p-4 md:p-5" data-testid="settlement">
      <h2 className="font-display text-3xl font-semibold tracking-[-0.03em]">Settlement</h2>

      {!ready ? (
        <p className="font-mono text-[13px] text-mute">
          No fill yet. The commit is waiting on a slot that {vm.entropyExists ? "is known" : "does not exist"}.
        </p>
      ) : (
        <>
          <Band
            bandBps={c.bandBps}
            fillBps={s.fillBpsFromCommit}
            pushBps={s.botPushBps}
          />

          <div data-testid="premium-split">
            <p className="font-mono text-[11px] uppercase tracking-[0.12em] text-mute">premium split</p>
            <div className="mt-2 flex h-8 w-full">
              <div className="flex items-center bg-pass px-2 font-mono text-[11px] text-paper" style={{ width: `${lpPct}%` }}>
                LP donate {fmtWeiEth(s.lpShareWei, 4)}
              </div>
              <div className="flex items-center bg-ink px-2 font-mono text-[11px] text-paper" style={{ width: `${100 - lpPct}%` }}>
                bounty
              </div>
            </div>
            <p className="mt-2 font-mono text-[12px] text-mute">
              {c.premiumBps} bps of amountIn · settler {fmtAddr(s.settler)}
            </p>
          </div>

          <dl className="grid grid-cols-2 gap-3 font-mono text-[12px] sm:grid-cols-4">
            <Meta k="block" v={fmtBlock(s.block)} href={explorerBlock(base, s.block)} />
            <Meta k="delay" v={`${s.delayBlocks} blocks / ${s.delaySeconds}s`} />
            <Meta k="amountOut" v={`${fmtWeiEth(s.amountOutWei, 3)} ETH`} />
            <Meta k="tx" v="open" href={explorerTx(base, s.tx)} testId="tx-link" />
          </dl>
        </>
      )}
    </section>
  );
}

function Meta({ k, v, href, testId }: { k: string; v: string; href?: string; testId?: string }) {
  return (
    <div>
      <dt className="uppercase tracking-[0.12em] text-mute">{k}</dt>
      <dd className="mt-1 text-ink">
        {href ? (
          <a data-testid={testId} href={href} target="_blank" rel="noreferrer" className="inline-flex items-center gap-1 underline">
            {v}
            <ArrowSquareOut size={12} />
          </a>
        ) : (
          v
        )}
      </dd>
    </div>
  );
}

function Band({ bandBps, fillBps, pushBps }: { bandBps: number; fillBps: number; pushBps: number }) {
  const max = 80;
  const toPct = (bps: number) => 50 + (bps / max) * 50;
  const left = toPct(-bandBps);
  const right = toPct(bandBps);
  const fill = toPct(fillBps);
  const wall = toPct(bandBps);
  const push = toPct(Math.min(pushBps, max));

  return (
    <div data-testid="band">
      <p className="font-mono text-[11px] uppercase tracking-[0.12em] text-mute">band</p>
      <div className="relative mt-3 h-24 bg-table">
        <div
          className="absolute inset-y-0 bg-ink/15"
          style={{
            left: `${left}%`,
            width: `${right - left}%`,
            backgroundImage:
              "repeating-linear-gradient(-45deg, transparent, transparent 5px, rgba(27,35,41,0.12) 5px, rgba(27,35,41,0.12) 6px)",
          }}
        />
        <div className="absolute inset-y-0 left-1/2 w-px bg-ink" />
        <div className="absolute inset-y-0 w-px bg-cadmium" style={{ left: `${left}%` }} />
        <div className="absolute inset-y-0 w-px bg-cadmium" style={{ left: `${right}%` }} />
        <div
          className="absolute top-1/2 h-3 w-3 -translate-x-1/2 -translate-y-1/2 bg-pass"
          style={{ left: `${fill}%` }}
          title={`fill +${fillBps} bps`}
        />
        <div
          className="absolute top-[18%] h-2 w-2 -translate-x-1/2 bg-loss"
          style={{ left: `${Math.min(push, wall)}%` }}
          title={`bot push ${pushBps} bps, wall`}
        />
        <p className="absolute bottom-1 left-1/2 -translate-x-1/2 font-mono text-[10px] uppercase tracking-[0.12em] text-mute">
          P0
        </p>
        <p className="absolute bottom-1 font-mono text-[10px] text-cadmium" style={{ left: `calc(${left}% + 4px)` }}>
          −b
        </p>
        <p className="absolute bottom-1 font-mono text-[10px] text-cadmium" style={{ right: `calc(${100 - right}% + 4px)` }}>
          +b
        </p>
      </div>
      <p className="mt-2 font-mono text-[12px] text-ink">
        Fill at +{fillBps} bps, inside ±{bandBps}. Bot push at +{pushBps} hits the wall. Settlement would revert.
      </p>
    </div>
  );
}
