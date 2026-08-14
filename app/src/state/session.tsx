import { createContext, useContext, useEffect, useMemo, useReducer, type Dispatch, type ReactNode } from "react";
import { BEATS, derive } from "@/lib/derive";
import { loadCommit } from "@/lib/chain";
import type { BeatId, Fixture, ViewModel } from "@/types";

export type Mode = "replay" | "live";

type State = {
  mode: Mode;
  fixture: Fixture;
  beat: BeatId;
  playing: boolean;
  searcherView: boolean;
  commitIdInput: string;
  live: ViewModel | null;
  liveError: string | null;
  liveLoading: boolean;
};

type Action =
  | { type: "set-mode"; mode: Mode }
  | { type: "set-beat"; beat: BeatId }
  | { type: "play" }
  | { type: "pause" }
  | { type: "step" }
  | { type: "toggle-searcher" }
  | { type: "set-commit-input"; value: string }
  | { type: "live-start" }
  | { type: "live-ok"; vm: ViewModel }
  | { type: "live-err"; error: string };

const ORDER: BeatId[] = BEATS.map((b) => b.id);

function nextBeat(id: BeatId): BeatId {
  const i = ORDER.indexOf(id);
  return ORDER[Math.min(i + 1, ORDER.length - 1)] ?? id;
}

function reducer(state: State, action: Action): State {
  switch (action.type) {
    case "set-mode":
      return { ...state, mode: action.mode, playing: false, liveError: null };
    case "set-beat":
      return { ...state, beat: action.beat, playing: false };
    case "play":
      return {
        ...state,
        playing: true,
        mode: "replay",
        beat: state.beat === "campaign" ? "gate" : state.beat,
      };
    case "pause":
      return { ...state, playing: false };
    case "step":
      return { ...state, beat: nextBeat(state.beat) };
    case "toggle-searcher":
      return { ...state, searcherView: !state.searcherView };
    case "set-commit-input":
      return { ...state, commitIdInput: action.value };
    case "live-start":
      return { ...state, liveLoading: true, liveError: null, mode: "live", playing: false };
    case "live-ok":
      return { ...state, liveLoading: false, live: action.vm, liveError: null, mode: "live" };
    case "live-err":
      return { ...state, liveLoading: false, liveError: action.error };
  }
}

const SessionCtx = createContext<{
  state: State;
  dispatch: Dispatch<Action>;
  vm: ViewModel;
} | null>(null);

export function SessionProvider({ fixture, children }: { fixture: Fixture; children: ReactNode }) {
  const [state, dispatch] = useReducer(reducer, {
    mode: "replay",
    fixture,
    beat: "commit",
    playing: false,
    searcherView: false,
    commitIdInput: fixture.commit.id,
    live: null,
    liveError: null,
    liveLoading: false,
  });

  useEffect(() => {
    if (!state.playing) return;
    const t = window.setTimeout(
      () => {
        if (state.beat === "campaign") {
          dispatch({ type: "pause" });
          return;
        }
        dispatch({ type: "step" });
      },
      state.beat === "reveal" ? 2400 : 1800,
    );
    return () => window.clearTimeout(t);
  }, [state.playing, state.beat]);

  const vm = useMemo(() => {
    if (state.mode === "live" && state.live) return state.live;
    const rec = BEATS.find((b) => b.id === state.beat) ?? BEATS[1];
    const block = rec.blockOf(state.fixture);
    return derive(state.fixture, block, state.beat);
  }, [state.mode, state.live, state.beat, state.fixture]);

  return <SessionCtx.Provider value={{ state, dispatch, vm }}>{children}</SessionCtx.Provider>;
}

export function useSession() {
  const ctx = useContext(SessionCtx);
  if (!ctx) throw new Error("useSession outside provider");
  return ctx;
}

export async function fetchLive(dispatch: Dispatch<Action>, fixture: Fixture, id: string) {
  dispatch({ type: "live-start" });
  try {
    const vm = await loadCommit(id.trim(), fixture);
    dispatch({ type: "live-ok", vm });
  } catch (err) {
    dispatch({ type: "live-err", error: err instanceof Error ? err.message : "Live read failed." });
  }
}
