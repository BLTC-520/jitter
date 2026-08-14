import { Pause, Play, SkipForward } from "@phosphor-icons/react";
import { BEATS } from "@/lib/derive";
import { fmtBlock } from "@/lib/format";
import { useSession } from "@/state/session";

export function Playback() {
  const { state, dispatch, vm } = useSession();
  const replay = state.mode === "replay";

  return (
    <div className="panel px-4 py-3 md:px-6" data-testid="playback">
      <div className="flex flex-col gap-3 lg:flex-row lg:items-center lg:justify-between">
        <div className="flex items-center gap-2">
          <button
            type="button"
            data-testid="play"
            disabled={!replay}
            onClick={() => dispatch({ type: state.playing ? "pause" : "play" })}
            className="flex h-9 w-9 items-center justify-center border border-ink bg-ink text-paper disabled:opacity-30"
            aria-label={state.playing ? "Pause replay" : "Play replay"}
          >
            {state.playing ? <Pause weight="fill" size={16} /> : <Play weight="fill" size={16} />}
          </button>
          <button
            type="button"
            disabled={!replay}
            onClick={() => dispatch({ type: "step" })}
            className="flex h-9 w-9 items-center justify-center border border-ink bg-panel text-ink disabled:opacity-30"
            aria-label="Next beat"
          >
            <SkipForward weight="fill" size={16} />
          </button>
          <p className="ml-2 font-mono text-[12px] tabular-nums text-ink">
            block {fmtBlock(vm.nowBlock)}
          </p>
        </div>

        <ol className="flex flex-wrap gap-1">
          {BEATS.map((b) => {
            const on = vm.beat === b.id;
            return (
              <li key={b.id}>
                <button
                  type="button"
                  data-testid={`beat-${b.id}`}
                  disabled={!replay}
                  onClick={() => dispatch({ type: "set-beat", beat: b.id })}
                  className={`border px-2.5 py-1 font-mono text-[11px] uppercase tracking-[0.12em] ${
                    on ? "border-ink bg-ink text-paper" : "border-rule bg-panel text-mute"
                  } disabled:opacity-40`}
                >
                  {b.label}
                </button>
              </li>
            );
          })}
        </ol>
      </div>
    </div>
  );
}
