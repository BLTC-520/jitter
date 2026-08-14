# Jitter

A Uniswap v4 hook that absorbs a large exact-input swap at commit and settles it at a slot that cannot be computed until after commit is irreversible. In-range LPs are paid a premium for the wait.

UHI10 — The Fair Flow Frontier. Spec: [`Jitter_PRD.md`](Jitter_PRD.md). Glossary: [`CONTEXT.md`](CONTEXT.md). Demo runbook (Anvil C5, D8 P&L, what to walk): [`DEMO.md`](DEMO.md).

## What is implemented

| Deliverable | Status |
|---|---|
| D0 same-tx absorb/settle spike | Frozen in `src/spike/JitterHookSameTx.sol` |
| D1 ERC-6909 custody + beneficiary + cancel | Done |
| D2 two-phase settle | Done |
| D3 uncomputable exact slot (`BlockhashEntropy`) | Done (C1) |
| D4 `PoolObservation` EWMA | Done (T12) |
| D5 `JitterMath` closed forms + full gate | Done (C6 vectors) |
| D6 price band, revert on breach | Done (Q1 = revert) |
| D7 80/20 premium + `donate` | Done (C5) |
| D8 adversary harness | Done (C2, C4) — `test/SandwichComparison.t.sol` |
| D9 `PythEntropy` | Interface stub only |
| D10 backtest | Python reference in `sim/jitter_math.py` |

## Q1 (band breach)

**Revert.** Edge-fill is the stretch. D0 same-tx accounting was clean; the band still ships as revert because griefing-vs-complexity is a D6 product call, not an accounting one. See `docs/adr/0002-q1-band-revert.md`.

`κ = 0.5` and `λ = 1.0` are declared assumptions, not pool state.

## Slot

`executionSlot = target + 1 + (entropy % window)`. The `+1` is required because `blockhash(target)` is zero in block `target`. Settlement is `block.number == slot`, not a lower bound. See `docs/adr/0001-prd-is-spec-slot-plus-one.md`.

## Evidence UI

The frontend is a read-only instrument, not a swap page. It makes the missing `executionSlot` visible.

```bash
cd app && npm install && npm run dev
```

Replay is the default (`app/public/fixtures/sepolia-run.json`). Live mode pastes a commit id and reads `commits[id]`, `blockhash`, and events. See [`app/README.md`](app/README.md).

## Test

```bash
forge test --match-contract Jitter -vv
```

## Deploy

Local Anvil first. The script deploys a PoolManager, test routers, mock tokens, `BlockhashEntropy`, a CREATE2-mined `JitterHook`, initializes a 0.05% pool, warms the EWMA, and runs a pass-through smoke swap.

```bash
# one shot: start Anvil if needed, then broadcast
./script/deploy-anvil.sh
```

Or by hand:

```bash
anvil --hardfork cancun --code-size-limit 100000
# another terminal
source .env  # or export ANVIL_PRIVATE_KEY from .env.example
forge script script/DeployAnvil.s.sol:DeployAnvil \
  --rpc-url http://127.0.0.1:8545 \
  --broadcast \
  --slow \
  --private-key "$ANVIL_PRIVATE_KEY"
```

Addresses land in `deployments/31337.json`.

Testnets (after Anvil looks right):

```bash
# Ethereum Sepolia — BlockhashEntropy + hook against the canonical PoolManager
forge script script/DeploySepolia.s.sol:DeploySepolia \
  --rpc-url "$SEPOLIA_RPC_URL" --broadcast --private-key "$PRIVATE_KEY" --verify

# Unichain Sepolia — PythEntropy is still a D9 stub (`request` reverts)
forge script script/DeployUnichain.s.sol:DeployUnichain \
  --rpc-url "$UNICHAIN_SEPOLIA_RPC_URL" --broadcast --private-key "$PRIVATE_KEY" --verify
```

Hook permission bits are mined into the address via the CREATE2 factory at `0x4e59b44847b379578588920cA78FbF26c0B4956C`. Anvil predeploys that factory.

## Venues

| Chain | PoolManager |
|---|---|
| Ethereum Sepolia | `0xE03A1074c86CFeDd5C142C4F04F1a1536e203543` |
| Unichain Sepolia | `0x00B036B58a818B1BC34d502D3fE730Db729e62AC` |

Addresses from [Uniswap v4 deployments](https://developers.uniswap.org/docs/protocols/v4/deployments) (2026-08-14). They are not the same across chains.
