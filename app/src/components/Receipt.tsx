import { useEffect, useState, type ReactNode } from "react";
import { motion, useReducedMotion } from "motion/react";
import { fmtAddr, fmtBlock } from "@/lib/format";
import { useSession } from "@/state/session";

export function Receipt() {
  const { state, dispatch, vm } = useSession();
  const reduce = useReducedMotion();
  const committed = vm.beat !== "gate" || state.mode === "live";
  const showSlotNumber = state.searcherView ? vm.searcherJitterSlot != null : vm.slot != null;
  const slotNumber = state.searcherView ? vm.searcherJitterSlot : vm.slot;
  const [stage, setStage] = useState(0);

  useEffect(() => {
    if (!vm.revealed) {
      setStage(0);
      return;
    }
    if (reduce) {
      setStage(2);
      return;
    }
    setStage(0);
    const a = window.setTimeout(() => setStage(1), 420);
    const b = window.setTimeout(() => setStage(2), 1180);
    return () => {
      window.clearTimeout(a);
      window.clearTimeout(b);
    };
  }, [vm.revealed, vm.slot, reduce]);

  const chipsCollapsed = vm.revealed && stage >= 1;
  const voidFilled = showSlotNumber && (reduce || !vm.revealed || stage >= 2);

  return (
    <section className="panel flex flex-col gap-5 p-4 md:p-5" data-testid="receipt">
      <div className="flex flex-wrap items-start justify-between gap-3">
        <h2 className="font-display text-3xl font-semibold tracking-[-0.03em]">Commit receipt</h2>
        <button
          type="button"
          data-testid="searcher-toggle"
          onClick={() => dispatch({ type: "toggle-searcher" })}
          aria-pressed={vm.beat === "gate" ? false : state.searcherView}
          className={`border px-3 py-1 font-mono text-[11px] uppercase tracking-[0.12em] ${
            state.searcherView ? "border-ink bg-ink text-paper" : "border-ink bg-panel text-ink"
          }`}
        >
          {state.searcherView ? "Searcher view on" : "Searcher view"}
        </button>
      </div>

      {!committed ? (
        <p className="font-mono text-[13px] text-mute">No commit yet. The pool is still deciding.</p>
      ) : (
        <>
          <dl className="grid gap-4">
            <Row k="targetBlock" testId="target-block">
              <span className="font-display text-4xl font-semibold tabular-nums tracking-[-0.03em]">
                {fmtBlock(vm.fixture.commit.targetBlock)}
              </span>
            </Row>
            <div>
              <p className="font-mono text-[11px] uppercase tracking-[0.12em] text-mute">executionSlot</p>
              <div
                data-testid="execution-slot"
                className={`mt-2 min-h-[7.5rem] px-4 py-4 ${voidFilled ? "bg-ink text-paper" : "void"}`}
              >
                {voidFilled && slotNumber != null ? (
                  <p className="font-display text-[clamp(2.8rem,8vw,5.2rem)] font-semibold leading-[0.9] tracking-[-0.04em] tabular-nums">
                    {fmtBlock(slotNumber)}
                  </p>
                ) : (
                  <p data-testid="slot-reason" className="max-w-[36ch] font-mono text-[13px] leading-relaxed">
                    {vm.slotReason ?? "entropy does not exist."}
                  </p>
                )}
              </div>
            </div>
          </dl>

          <div>
            <p className="mb-2 font-mono text-[11px] uppercase tracking-[0.12em] text-mute">
              W candidates · {vm.candidates.length} blocks, indistinguishable
            </p>
            <ol className="grid grid-cols-4 gap-1 sm:grid-cols-8" data-testid="chips">
              {vm.candidates.map((block, i) => {
                const isSlot = vm.slot === block;
                const dim = chipsCollapsed && !isSlot;
                const hit = chipsCollapsed && isSlot;
                return (
                  <motion.li
                    key={block}
                    initial={false}
                    animate={{
                      opacity: dim ? 0.22 : 1,
                      y: 0,
                    }}
                    transition={{
                      duration: reduce ? 0 : 0.65,
                      delay: reduce || !chipsCollapsed ? 0 : isSlot ? 0.08 : i * 0.035,
                      ease: [0.16, 1, 0.3, 1],
                    }}
                    className={`border px-1 py-3 text-center ${
                      hit ? "border-cadmium bg-ink text-paper" : "border-ink bg-paper text-ink"
                    }`}
                  >
                    <span className="block font-mono text-[10px] tabular-nums leading-none">{block}</span>
                    {hit ? (
                      <span className="mt-2 block font-mono text-[9px] uppercase tracking-[0.14em] text-cadmium">
                        slot
                      </span>
                    ) : (
                      <span className="mt-2 block font-mono text-[9px] uppercase tracking-[0.14em] text-mute">
                        maybe
                      </span>
                    )}
                  </motion.li>
                );
              })}
            </ol>
          </div>

          {state.searcherView ? (
            <div className="grid gap-px bg-rule md:grid-cols-2" data-testid="searcher-compare">
              <Observer
                title="Jitter · public state"
                field="executionSlot"
                value={
                  vm.searcherJitterSlot != null
                    ? fmtBlock(vm.searcherJitterSlot)
                    : "unreadable. executionSlot reverts."
                }
                empty={vm.searcherJitterSlot == null}
              />
              <Observer
                title="AsyncSwap · public state"
                field="validAfter"
                value={String(vm.searcherAsyncValidAfter)}
                empty={false}
                testId="searcher-async"
              />
            </div>
          ) : (
            <p className="font-mono text-[12px] text-mute">
              Beneficiary {fmtAddr(vm.fixture.commit.beneficiary)}
              <span className="mx-2 text-rule">/</span>
              window {vm.fixture.commit.window}
              <span className="mx-2 text-rule">/</span>K {vm.fixture.commit.k}
            </p>
          )}
        </>
      )}
    </section>
  );
}

function Row({ k, children, testId }: { k: string; children: ReactNode; testId?: string }) {
  return (
    <div data-testid={testId}>
      <dt className="font-mono text-[11px] uppercase tracking-[0.12em] text-mute">{k}</dt>
      <dd>{children}</dd>
    </div>
  );
}

function Observer({
  title,
  field,
  value,
  empty,
  testId,
}: {
  title: string;
  field: string;
  value: string;
  empty: boolean;
  testId?: string;
}) {
  return (
    <article className="bg-panel p-3" data-testid={testId}>
      <p className="font-mono text-[11px] uppercase tracking-[0.12em] text-mute">{title}</p>
      <p className="mt-2 font-mono text-[11px] uppercase tracking-[0.12em]">{field}</p>
      <p className={`mt-1 font-mono text-[13px] leading-snug ${empty ? "text-cadmium" : "text-ink"}`}>{value}</p>
    </article>
  );
}
