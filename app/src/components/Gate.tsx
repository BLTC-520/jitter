import { closedForms } from "@/lib/derive";
import { fmtBps, fmtEff } from "@/lib/format";
import { QUADRANT_LABEL, SIGMA_SPLIT_BPS, quadrant } from "@/lib/regime";
import { useSession } from "@/state/session";
import type { Quadrant } from "@/types";

const CELLS: Quadrant[] = ["volatile-chop", "fast-trend", "quiet-chop", "quiet-trend"];

export function Gate() {
  const { vm } = useSession();
  const g = vm.fixture.gate;
  const q = quadrant(g.sigmaBps, g.efficiency, SIGMA_SPLIT_BPS, g.epsMax);
  const forms = closedForms(vm.fixture);
  const corridor = q === "volatile-chop";

  return (
    <section className="panel flex flex-col gap-6 p-4 md:p-5" data-testid="gate">
      <h2 className="font-display text-3xl font-semibold tracking-[-0.03em]">Gate</h2>

      <div data-testid="regime" className="grid gap-4">
        <dl className="grid grid-cols-2 gap-4">
          <div>
            <dt className="font-mono text-[11px] uppercase tracking-[0.12em] text-mute">sigma_b</dt>
            <dd className="font-display text-4xl font-semibold tabular-nums leading-none tracking-[-0.03em]">
              {g.sigmaBps.toFixed(2)}
              <span className="ml-1 text-base font-normal text-mute">bps</span>
            </dd>
          </div>
          <div>
            <dt className="font-mono text-[11px] uppercase tracking-[0.12em] text-mute">efficiency</dt>
            <dd className="font-display text-4xl font-semibold tabular-nums leading-none tracking-[-0.03em]">
              {fmtEff(g.efficiency)}
            </dd>
            <Bar value={g.efficiency} mark={g.epsMax} max={1} label={`ε_max ${g.epsMax.toFixed(2)}`} />
          </div>
        </dl>

        <div className="grid grid-cols-2 gap-px bg-rule" role="list" aria-label="Regime">
          {CELLS.map((cell) => {
            const on = cell === q;
            return (
              <div
                key={cell}
                role="listitem"
                className={`px-3 py-3 font-mono text-[11px] uppercase tracking-[0.12em] ${
                  on ? "bg-ink text-paper" : "bg-panel text-mute"
                }`}
              >
                {QUADRANT_LABEL[cell]}
                {on ? <span className="mt-1 block text-[10px] tracking-[0.1em]">now</span> : null}
              </div>
            );
          })}
        </div>
        <p className="font-mono text-[12px] text-mute">
          {corridor
            ? "Corridor holds. Volatility is high enough and the book is chopping."
            : "Outside the corridor. The hook will not absorb."}
        </p>
      </div>

      <div data-testid="delta-bar">
        <div className="flex items-baseline justify-between gap-3">
          <p className="font-mono text-[11px] uppercase tracking-[0.12em] text-mute">this swap vs threshold</p>
          <p className="font-mono text-[12px] tabular-nums">
            delta {fmtBps(g.deltaBps, 0)} / delta_min {fmtBps(g.deltaMinBps, 0)}
          </p>
        </div>
        <Bar value={g.deltaBps} mark={g.deltaMinBps} max={80} label="δ_min" />
        <p className="mt-2 font-mono text-[12px] text-ink">
          {g.deltaBps >= g.deltaMinBps
            ? "Qualifies. Size is above the closed-form floor."
            : "Too small. Pass-through."}
        </p>
      </div>

      <div data-testid="params" className="grid grid-cols-3 gap-px bg-rule">
        <Param k="W" v={String(vm.fixture.commit.window)} unit="blocks" form={forms.window} />
        <Param k="b" v={String(vm.fixture.commit.bandBps)} unit="bps" form={forms.band} />
        <Param k="premium" v={String(vm.fixture.commit.premiumBps)} unit="bps" form={forms.premium} />
      </div>
      <p className="font-mono text-[11px] leading-relaxed text-mute">
        kappa, lambda, z are declared assumptions, not pool state. {forms.deltaMin}. {forms.plugged}
      </p>

      <div data-testid="refusals" className="grid gap-3">
        <p className="font-display text-xl font-semibold tracking-[-0.02em]">Refusals</p>
        {vm.fixture.refusals.map((r) => (
          <article key={r.kind} className="border border-ink bg-paper px-3 py-3">
            <p className="font-mono text-[11px] uppercase tracking-[0.12em] text-cadmium">{r.label}</p>
            <p className="mt-1 text-[14px] leading-snug">{r.detail}</p>
          </article>
        ))}
      </div>
    </section>
  );
}

function Param({ k, v, unit, form }: { k: string; v: string; unit: string; form: string }) {
  return (
    <div className="bg-panel px-3 py-3">
      <p className="font-mono text-[11px] uppercase tracking-[0.12em] text-mute">{k}</p>
      <p className="font-display text-3xl font-semibold tabular-nums leading-none">
        {v}
        <span className="ml-1 text-sm font-normal text-mute">{unit}</span>
      </p>
      <p className="mt-2 font-mono text-[11px] leading-snug text-mute">{form}</p>
    </div>
  );
}

function Bar({ value, mark, max, label }: { value: number; mark: number; max: number; label: string }) {
  const v = Math.min(100, (value / max) * 100);
  const m = Math.min(100, (mark / max) * 100);
  return (
    <div className="relative mt-2 h-3 bg-table">
      <div className="absolute inset-y-0 left-0 bg-ink" style={{ width: `${v}%` }} />
      <div
        className="absolute inset-y-[-3px] w-[2px] bg-cadmium"
        style={{ left: `${m}%` }}
        title={label}
      />
    </div>
  );
}
