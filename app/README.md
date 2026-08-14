# Jitter evidence UI

Read-only instrument for the UHI10 demo. It does not swap. It makes the missing settlement slot visible.

## Run

```bash
cd app
npm install
npm run dev
```

Open http://localhost:5173. Press Play. The demo lives on the Commit → Still empty → Reveal beats.

## Replay

Default. The page reads `public/fixtures/sepolia-run.json`.

The checked-in file is shaped from `Jitter_PRD.md` §5.5 and the SandwichComparison campaign, not a recorded Sepolia run. When you have a real recording (commit, reveal, settle, donate, bot loss), replace that file. Keep the same schema. The masthead will say "Recorded Sepolia run" once `provenance.kind` is `sepolia-recording`.

## Live

Set `VITE_SEPOLIA_RPC` and `VITE_HOOK_ADDRESS` (see `.env.example`). Paste a commit id. The UI reads `commits[id]`, `executionSlot` (and treats a revert as absence), `observation`, and `Committed` / `Settled` logs. No wallet. No backend.

Gate δ, refusals, and adversary P&L that the hook does not store stay as fixture overlay and are labeled.

## What it must not grow

Token selectors, price charts, wallet-connect polish, routing, theme toggles, APR.
