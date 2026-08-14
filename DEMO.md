# Jitter — session notes and demo runbook

UHI10 / The Fair Flow Frontier. This is what we built and measured in the
local Anvil + D8 session, and how to show it. Spec: [`Jitter_PRD.md`](Jitter_PRD.md).
Language: [`CONTEXT.md`](CONTEXT.md).

The UI is a **read-only instrument**. It does not swap, connect a wallet, or
talk to Anvil unless you wire live mode — and live mode is Sepolia-shaped.
Anvil is backstage. Replay is the stage.

---

## Two claims. Do not mix them

| | Say this | Do not say this |
|---|---|---|
| **C5** | On Settle, the Premium’s 80% is `donate()`’d into `feeGrowthGlobal`. In-range LPs receive it the next time they collect. | LPs “claim” from a Jitter button. |
| **C8** | Struck through. Unmeasured. | “LPs are more profitable under Jitter.” |

LPs never call `claim`. The proof is **fee growth after settle > fee growth before settle**, plus the settler bounty (20%) on the same transaction.

---

## What shipped this session

### Deploy

| File | Role |
|---|---|
| `script/JitterDeployBase.sol` | CREATE2 mine against Arachnid’s factory `0x4e59…4956C` |
| `script/DeployAnvil.s.sol` | Full local stack: PoolManager, routers, mock tokens, `BlockhashEntropy`, mined hook, 0.05% pool, EWMA warm-up, pass-through smoke swap |
| `script/DeploySepolia.s.sol` | Entropy + hook against the canonical Sepolia PoolManager |
| `script/DeployUnichain.s.sol` | Same shape; `PythEntropy.request` still `NotWired` (D9) |
| `script/deploy-anvil.sh` | Start Anvil if needed, broadcast with `--slow` |

`--slow` is required on Anvil so each `syncObservation` is its own block. Pin 300k gas on those calls — Foundry simulates the whole script in one block and otherwise underprices the fold path.

Anvil automine puts `cast send` in `now+1`. `settle-anvil.sh` therefore sits on **slot − 1** so the settle tx lands **on** the slot. `block.number == slot`, not `>=`.

### C5 on Anvil (measured)

Fresh deploy → absorb 80 ether → settle at exact slot 58.

| | |
|---|---|
| Commit | `0x3939b26308242833f9755f73047c5eafdbda981b316bf809f3612540a95a4d8d` |
| Status after | `2` (Settled) |
| `feeGrowthGlobal0` before | `1.70e28` (smoke-swap LP fee only) |
| `feeGrowthGlobal0` after | `2.23e33` |
| Donate | `0.0256` token0 (80% of 0.032 premium) |
| Bounty | `0.0064` token0 (20%) |
| Premium | 80 ether × 4 bps = 0.032 ether |

Reproduce:

```bash
./script/c5-anvil.sh
# or the unit test, which is the portable measurement
forge test --match-test test_C5_donateIncreasesFeeGrowthAndPaysBounty -vv
```

### D8 adversary harness (measured)

Three pools, one `SandwichBot`, one 80 ether victim. The only variable is the hook.

```
forge test --match-test test_D8_pnlCrossesZeroOnce -vv
```

| Pool | Attacker P&L (token0+token1 wei, 1:1 start) |
|---|---|
| Baseline (no hook) | **+0.075 ether** |
| AsyncSwap (prior-art reproduction) | **+0.313 ether** — sandwich + 0.3% executor fee |
| Jitter | **−0.016 ether** — exhaustion across the window |

P&L crosses zero once, between AsyncSwap and Jitter. That is Demo Day beat 4.

`src/AsyncSwapHook.sol` is **not a product**. It encodes the documented prior-art issues: delay computable at commit, `validAfter` is a floor, `sender` (the router) is stored as owner. Attack legs on the bot are exact-out so they do not trip the size gate.

Full suite: `forge test --match-contract SandwichComparison -vv` (8/8).

The evidence UI fixture columns were updated to these measured nets. Per-block unwind rows stay the C2 *shape* (one hit, rest misses). The page is still `shaped-from-spec`, not a Sepolia recording.

---

## How to run

### Tests

```bash
forge test --match-contract Jitter -vv
forge test --match-test test_D8_pnlCrossesZeroOnce -vv
```

### Local chain

```bash
# Anvil account 0 is public. Never use it on a real network.
./script/deploy-anvil.sh
./script/c5-anvil.sh          # deploy + absorb + exact-slot settle + fee growth
```

Addresses: `deployments/31337.json` (gitignored). Anvil key is in `.env.example`.

### UI

```bash
cd app && npm install && npm run dev
```

Open http://localhost:5173. Default is **fixture replay**, masthead **“Fixture replay”**. Play. Do not paste an Anvil commit id into Live — the client is hardcoded as Sepolia and an unsettled read still overlays fixture settlement.

### Sepolia (script ready, not broadcast in this session)

```bash
forge script script/DeploySepolia.s.sol:DeploySepolia \
  --rpc-url "$SEPOLIA_RPC_URL" --broadcast --private-key "$PRIVATE_KEY" --verify
```

---

## What to walk (90 seconds)

Press **Play**. The demo lives on **Commit → Still empty → Reveal**.

| Beat | What they should see | Claim |
|---|---|---|
| Gate | Corridor on. δ ≥ δ_min. Refusals: too small, trending. | C6 / C7 |
| Commit | `targetBlock` is a number. **`executionSlot` is a void.** Eight **maybe** chips. | C1 |
| Still empty | Still no number. | Searchers have nothing to race |
| Reveal | Void fills. One chip marked **slot**. | Entropy exists only after `target+1` |
| Settle | Fill inside the band. 80/20 bar. LP fee growth moves. | C3 + C5 |
| Campaign | Baseline +, Async +, Jitter − | C2 / C4 |

**Searcher view** on Commit / Still empty: Jitter `executionSlot` reverts; AsyncSwap already published `validAfter`. Do not stay on it after Reveal.

Footer: C8 stays struck through. Say that out loud.

Spoken spine:

1. Private RPC saves the user and starves the pool.
2. Delay hooks already exist. AsyncSwap still publishes *when*.
3. Jitter deletes the when: absorb now, slot from entropy that does not exist yet, fill inside a vol band.
4. Play empty slot → Reveal → Campaign crosses zero.
5. Donate is in the same tx as settle. We did not measure LP P&L.

If a judge asks “did LPs actually get paid?”: terminal, `test_C5` or the Anvil fee-growth table above. Do not point at the fixture LP panel and call it a recording.

---

## Slot (load-bearing)

```
executionSlot = target + 1 + (entropy % window)
```

`+1` exists because `blockhash(target)` is zero in block `target`. Settlement is the exact slot. A lower bound reintroduces an attacker-chosen window (prior-art issue (b)). ADR: `docs/adr/0001-prd-is-spec-slot-plus-one.md`.

`κ = 0.5` and `λ = 1.0` are declared assumptions, not pool state.

---

## Still not claimed

- **C8** LP profitability over live flow.
- **D9** Pyth on Unichain (`request` reverts).
- **D10** Historical backtest as measured C7 (Python reference only).
- A Sepolia *recording* in the UI (`provenance.kind` is still `shaped-from-spec`).
- Pointing Live at Anvil.

---

## Layout

```
src/JitterHook.sol            gate, commit, settle, donate
src/AsyncSwapHook.sol         prior-art reproduction (D8 only)
src/SandwichBot.sol           attacker, both modes
src/entropy/BlockhashEntropy.sol
src/params/JitterMath.sol     closed forms, no storage
script/DeployAnvil.s.sol
script/DeploySepolia.s.sol
script/c5-anvil.sh
test/SandwichComparison.t.sol
test/JitterAccounting.t.sol   includes C5
app/                          evidence UI
```
