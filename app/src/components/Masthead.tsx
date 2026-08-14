import { useSession, fetchLive } from "@/state/session";
import { liveConfig } from "@/lib/chain";

export function Masthead() {
  const { state, dispatch, vm } = useSession();
  const liveReady = liveConfig() != null;

  return (
    <header className="panel px-4 py-5 md:px-6" data-testid="masthead">
      <div className="flex flex-col gap-4 lg:flex-row lg:items-end lg:justify-between">
        <div>
          <p className="font-display text-[clamp(2.4rem,6vw,4.6rem)] font-semibold leading-[0.9] tracking-[-0.04em]">
            Jitter
          </p>
          <p className="mt-2 max-w-[34ch] text-[1.05rem] leading-snug text-ink">
            The settlement slot does not exist yet.
          </p>
        </div>

        <form
          className="flex w-full max-w-xl flex-col gap-2"
          onSubmit={(e) => {
            e.preventDefault();
            void fetchLive(dispatch, state.fixture, state.commitIdInput);
          }}
        >
          <label htmlFor="commit-id" className="font-mono text-[11px] uppercase tracking-[0.14em] text-mute">
            Commit id
          </label>
          <div className="flex flex-col gap-2 sm:flex-row">
            <input
              id="commit-id"
              data-testid="commit-input"
              value={state.commitIdInput}
              onChange={(e) => dispatch({ type: "set-commit-input", value: e.target.value })}
              spellCheck={false}
              autoComplete="off"
              className="min-w-0 flex-1 border border-ink bg-paper px-3 py-2 font-mono text-[12px] text-ink"
            />
            <button
              type="submit"
              className="border border-ink bg-ink px-4 py-2 font-mono text-[12px] uppercase tracking-[0.12em] text-paper active:translate-y-px disabled:cursor-not-allowed disabled:opacity-40"
              disabled={state.liveLoading}
            >
              {state.liveLoading ? "Reading" : "Read chain"}
            </button>
          </div>
          <div className="flex flex-wrap items-center gap-3 font-mono text-[11px] uppercase tracking-[0.12em]">
            <div className="flex border border-ink" role="group" aria-label="Source">
              <button
                type="button"
                data-testid="mode-replay"
                onClick={() => dispatch({ type: "set-mode", mode: "replay" })}
                className={`px-3 py-1 ${state.mode === "replay" ? "bg-ink text-paper" : "bg-panel text-ink"}`}
              >
                Replay
              </button>
              <button
                type="button"
                data-testid="mode-live"
                onClick={() => dispatch({ type: "set-mode", mode: "live" })}
                className={`border-l border-ink px-3 py-1 ${state.mode === "live" ? "bg-ink text-paper" : "bg-panel text-ink"}`}
              >
                Live
              </button>
            </div>
            <span className="text-mute">
              {state.mode === "replay"
                ? vm.fixture.provenance.kind === "sepolia-recording"
                  ? "Recorded Sepolia run"
                  : "Fixture replay"
                : liveReady
                  ? "Read-only Sepolia"
                  : "RPC not configured"}
            </span>
          </div>
          {state.liveError ? (
            <p className="font-mono text-[12px] text-loss" role="alert">
              {state.liveError}
            </p>
          ) : null}
        </form>
      </div>
    </header>
  );
}
