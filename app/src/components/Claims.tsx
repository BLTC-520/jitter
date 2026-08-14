import { useSession } from "@/state/session";

export function Claims() {
  const { vm, state } = useSession();
  const items = [
    { id: "C1", label: "slot absent at commit", on: vm.beat !== "gate" && !vm.entropyExists },
    { id: "C2", label: "exhaustion loses", on: vm.beat === "campaign" || (vm.settled && vm.beat === "settle") },
    { id: "C3", label: "band caps the hit", on: vm.settled },
    { id: "C5", label: "donate reaches LPs", on: vm.settled },
    { id: "C6", label: "closed form", on: true },
    { id: "C7", label: "refuses to fire", on: true },
    { id: "C8", label: "LP yield not claimed", on: false, mute: true },
  ];

  return (
    <footer className="panel px-4 py-4 md:px-6">
      <ul className="flex flex-wrap gap-x-5 gap-y-2 font-mono text-[11px] uppercase tracking-[0.12em]">
        {items.map((c) => (
          <li key={c.id} className={c.mute ? "text-mute line-through" : c.on ? "text-ink" : "text-rule"}>
            {c.id} {c.label}
          </li>
        ))}
      </ul>
      <p className="mt-3 max-w-[80ch] font-mono text-[11px] leading-relaxed text-mute">
        {vm.fixture.provenance.note} Source: {vm.fixture.provenance.source}. Mode: {state.mode}.
      </p>
    </footer>
  );
}
