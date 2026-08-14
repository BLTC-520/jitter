# Jitter — Product Requirements Document

**A Uniswap v4 hook that makes a swap's landing time uncomputable and pays in-range LPs for the wait.**

| | |
|---|---|
| Cohort | UHI10 — The Fair Flow Frontier |
| Status | Specification, pre-implementation |
| Audience | Implementing engineer. Assumes v4 hook fluency, not familiarity with this design. |
| Primary venue | Ethereum Sepolia |
| Secondary venue | Unichain Sepolia (portability proof) |
| Owner | Brian |

---

## 0. How to read this document

Sections 1–3 are positioning and must be internalised before writing code, because several implementation decisions exist **only** to defend a specific claim on stage. Sections 4–7 are the specification. Section 8 is the work breakdown. Sections 9–12 are verification, evidence, and risk.

Where this document says **MUST**, the property is load-bearing for a claim we make publicly. Where it says **SHOULD**, it is a quality preference and may be traded for schedule.

Two conventions used throughout:

- `δ` (delta) always means the price impact of the swap under consideration, expressed in basis points.
- `σ_b` always means the pool's realised per-block volatility in basis points, measured from pool state only.

---

## 1. Problem statement

Every swap on a public AMM broadcasts two facts: what it will do, and when it will do it. Searchers monetise the second fact. The industry's answer has been to route flow away from the public venue — private RPCs, CoW, Flashbots Protect. This protects the user and starves the pool: the LP loses the fee on exactly the flow the protection was built around.

The alternative answer, dynamic fees, prices the risk but does not remove the information. A pool that still publishes when a swap lands remains attackable; the honest swapper subsidises the toxic one through a fee that cannot tell them apart.

**Jitter takes the third path: keep the flow in the pool, and delete the timing information.** A large swap that also sits inside a volatility corridor is absorbed at commit, settled at a block that nobody — including the swapper and the hook itself — can compute until after the commit is irreversible, and filled inside a price band derived from the pool's own volatility. The trader pays a premium for that certainty. In-range LPs receive it.

---

## 2. Prior art and what we actually claim

Randomised-delay hooks are not new. Three UHI cohorts shipped one. We do not claim the primitive.

| Project | Cohort | What it established |
|---|---|---|
| `MEV Prevention Agent` | UHI5 | Deferring high-slippage swaps via async execution |
| `ISP (Intent Sandwich Protector)` | UHI5 | Randomised delay + TWAP price bounds, no relayers |
| `AsyncSwapHook` | UHI7 | Size-gated custody + randomised delay, pure hook logic, deployed |

`AsyncSwapHook` (`TheOnma/async-swap-hook`, Sepolia `0x3874c14783b5D30f52972D0D6cAa09d04A0D4088`) is the closest predecessor and the one we cite by name. Its README documents a known limitation: the hook stops mempool-based sandwiching but remains vulnerable to execution-time sandwiching, because an attacker can front-run the `executeSwap()` call. It then concludes this cannot be solved at the smart-contract level alone.

**That conclusion is the thing Jitter disproves.** It can be solved at the contract level, with two mechanisms working together: a settlement slot that is a single block rather than the floor of a window, and a fill price bounded by a band derived from realised volatility.

Reading that contract also surfaced three issues the authors did not document. They are not for the stage — they are here because the implementing engineer must not reproduce them.

**(a) The randomness is derived entirely from commit-time inputs.** The seed combines `block.timestamp`, `block.prevrandao` and a `swapId` built from commit data, all fixed at the moment the commit transaction executes. The resulting `validAfter` is then emitted in the `SwapPaused` event and readable from a public mapping. There is no unpredictability to defeat.

**(b) `validAfter` is a lower bound, not a moment.** Execution is permitted anywhere in `[validAfter, validAfter + 660s]`. The randomisation shifts the start of an eleven-minute window; the actual instant is chosen by whoever calls `executeSwap()`. Since that call is permissionless, the attacker can be the caller — buying, triggering execution, and selling in a single atomic transaction, while collecting the 0.3% executor fee. This is the mechanism behind their documented limitation, and it is worse than "front-running": there is no race to win.

**(c) `sender` in `_beforeSwap` is the router, not the user.** Stored as the owner, it makes the router the recipient of output and the only address able to cancel. Their own test asserts this. On mainnet it strands user funds.

> **Disclosure note.** Issue (c) is a fund-loss bug in deployed (testnet) code. Report it privately to the author before Demo Day. Do not raise (a), (b) or (c) on stage. On stage we make exactly one claim about prior art: that execution-time sandwiching is solvable in-contract. Keep (b) in reserve for Q&A.

### 2.1 Claims register

Every public claim, and the strongest evidence we will have for it.

| # | Claim | Evidence tier | Produced by |
|---|---|---|---|
| C1 | The settlement slot is not computable at commit time | **Measured** | `test_jitter_slotIsNotDerivableAtCommit` |
| C2 | An exhaustion campaign across the window loses money | **Measured** | `test_jitter_exhaustionCampaignIsUnprofitable` |
| C3 | A single-shot sandwich on settlement is capped below cost | **Measured** | `test_jitter_bandCapsExtractionOnTheHit` |
| C4 | Prior-art delay hooks remain sandwichable | **Measured** | `test_asyncSwap_sandwichSurvivesTheDelay` |
| C5 | The premium reaches in-range LPs | **Measured** | `test_donate_increasesInRangeFeeGrowth` |
| C6 | Parameters are derived from pool state, not hand-tuned | **Measured** | `test_parameters_matchClosedForm` |
| C7 | Delay declines to fire in trending regimes | **Simulated** | Backtest harness (D10) |
| C8 | LPs are more profitable under Jitter | **Hypothesis — unproven** | Not claimed |

**C8 must never be stated as fact in any artefact.** Slides, README, video, and verbal delivery all treat LP profitability as an open question requiring live flow over weeks.

---

## 3. Non-goals

- Jitter is **not** a private mempool. On a sequencer-private L2 there is no front-run to break; its value there is inventory pricing, not sandwich defence. Say this before a judge says it.
- Jitter does **not** eliminate price risk. It prices it and declines to fire where the price risk exceeds the MEV avoided.
- Jitter does **not** produce a P&L for LPs in this cohort.
- No AVS, no solver network, no off-chain oracle, no relayer, no keeper infrastructure. Any deliverable that introduces one has failed the brief.

---

## 4. Mechanism specification

### 4.1 Lifecycle

```
block n        beforeSwap  → gate evaluates → absorb input, mint claim,
                             record targetBlock = n + K, snapshot W, b, p
block n..n+K   (nothing derivable — the entropy source does not exist)
block n+K+1    entropy readable → executionSlot = targetBlock + (H mod W)
block ≥ slot   settle() permissionless → real swap → band check →
                             donate premium → pay bounty → release output
block ≥ expiry cancel() → beneficiary reclaims input
```

### 4.2 Gate

A swap is deferred if and only if **all** of the following hold. Any failure passes the swap through untouched.

| Condition | Meaning |
|---|---|
| `params.amountSpecified < 0` | Exact-input only. Exact-output has no stable notional to price a premium against. |
| `hookData` decodes a non-zero `beneficiary` | See §4.7. Absent beneficiary MUST revert, not default. |
| `σ_b ≥ σ_min` | Pool is inside the volatility corridor |
| `efficiency < ε_max` | Regime is choppy, not trending |
| `δ ≥ δ_min(σ_b)` | Swap is large enough that delay is worth it |
| `b(σ_b, W) ≤ δ` | A feasible price band exists |

`δ` is computed from the swap's own size against current pool depth, in the same way `AsyncSwapHook._isLargeSwap` derives virtual reserves from `L` and `sqrtPriceX96` — that part of their contract is correct and worth reusing.

`ε_max` defaults to `0.40`. Rationale: trending markets are precisely where waiting hurts the swapper, so the gate must refuse to fire there. This turns the largest open risk in the design into a designed guardrail, and it is the single most defensible answer to "what if the price runs against them?"

### 4.3 Volatility and trend measurement

Both signals come from tick differences and nothing else. **A tick is a log price:** `1.0001^1 - 1 = 1 bp`, so `|Δtick|` is already a per-move return in basis points. No oracle, no external feed, no conversion constant.

Accumulate **per block**, not per swap, so that `σ_b` is directly the per-block volatility the parameter formulas require.

```solidity
struct PoolObs {
    int24  lastTick;
    uint32 lastBlock;
    int32  blockNet;      // signed tick movement within the current block
    uint32 blockAbs;      // unsigned tick movement within the current block
    uint64 ewmaVar;       // EWMA of (per-block net)^2   → σ_b = sqrt(ewmaVar)
    uint64 ewmaNet;       // EWMA of |per-block net|
    uint64 ewmaAbs;       // EWMA of  per-block abs
}
```

On `afterSwap`: if `block.number != lastBlock`, fold `blockNet` and `blockAbs` into the three EWMAs with `N = 32`, then reset the intra-block counters. Always update `lastTick`.

```
σ_b        = sqrt(ewmaVar)                    // basis points
efficiency = ewmaNet / ewmaAbs                // 0 = pure chop, 1 = pure trend
```

`ewmaVar` on the *net* per-block move (not the sum of absolute moves) is deliberate: variance of the block-to-block price change is what the random-walk model in §5 requires. Using `blockAbs` there would overstate σ by counting round trips inside a block.

**Warm-up.** Until at least `N` blocks have been observed, the gate MUST NOT fire. An unseeded EWMA produces garbage parameters. Track an observation counter and pass everything through until it clears.

### 4.4 Entropy

```solidity
interface IJitterEntropy {
    function request(bytes32 id, uint256 targetBlock) external payable;
    function ready(bytes32 id) external view returns (bool);
    function value(bytes32 id) external view returns (uint256);
}
```

Two adapters, one interface, an explicit trust model per venue.

**`BlockhashEntropy` — Ethereum Sepolia / L1.** `request` is a no-op. `value` returns `uint256(blockhash(targetBlock))`, reverting when zero.

Two hard constraints follow from `blockhash` semantics and MUST be enforced:

1. `K ≥ 2`. A proposer has roughly one slot of lookahead and one bit of withholding bias. `K = 1` hands them the draw.
2. `targetBlock + W + grace < targetBlock + 256`. `blockhash` retains 256 blocks; past that the entropy is permanently unreadable and the commit can only be cancelled. Cap `grace` at 200.

**`PythEntropy` — Unichain Sepolia.** `request` calls `requestV2` and pays the fee; the callback stores the result against `id`. Trust model: provider liveness plus reveal delay. Document that this adapter introduces a liveness dependency the blockhash adapter does not have — that honesty is worth more than pretending they are equivalent.

**Slot derivation.**

```solidity
function executionSlot(bytes32 id) public view returns (uint256) {
    Commit storage c = commits[id];
    if (!entropy.ready(id)) revert EntropyNotReady();
    return c.targetBlock + (entropy.value(id) % c.window);
}
```

`executionSlot` MUST revert before the entropy exists. Returning a sentinel would let an integrator mistake zero for a valid slot.

### 4.5 Settlement

`settle(bytes32 id)` is permissionless and MUST enforce:

```
require(block.number == executionSlot(id))     // exact slot, not a floor
require(status == Pending)
```

**`block.number == slot`, not `>=`.** This is the correction to prior art issue (b) and it is not optional. A lower bound reintroduces an attacker-chosen window; an exact slot means the attacker's atomic bundle either lands in that one block or does not exist. If nobody settles in that block, the commit becomes cancellable — see §4.7.

Inside `poolManager.unlock`:

1. Execute the real swap with the committed parameters.
2. **Band check.** Reject if the realised fill price falls outside `[P₀(1−b), P₀(1+b)]` where `P₀` is `sqrtPriceCommit`.
3. Split the premium: `donate()` the LP share to the pool, transfer the bounty to `msg.sender`.
4. Credit output to `beneficiary`.

### 4.6 Premium

```
p = λ · σ_b · sqrt(K + (W−1)/2)        [bps of amountIn]
LP share      = 80% → poolManager.donate(key, amount, 0, "")
settler share = 20% → transfer to msg.sender
```

The settler bounty is funded by the same premium. This is the answer to the failure `MEV Prevention Agent` reported — an executor with no incentive — and it closes the loop inside the pool with no external subsidy.

`donate()` reaches in-range LPs only, at the current price. That is the correct target: those are precisely the LPs bearing the inventory risk of the deferred swap.

### 4.7 Ownership, custody, cancellation

**Beneficiary.** `_beforeSwap` receives the router as `sender`. Storing it as the owner is the fund-loss bug in prior art. Jitter MUST take the beneficiary from `hookData` and MUST revert when it is absent or zero. There is no safe default.

**Custody.** Take the input as ERC-6909 claims (`take(..., true)`) rather than transferring ERC-20s out of the PoolManager. Value stays inside the singleton, gas is lower, and settlement burns the claim rather than re-approving.

**Cancellation.** After `targetBlock + W + grace`, or immediately once the entropy window has lapsed unreadable, the beneficiary may reclaim the full input. Cancellation MUST NOT be available before the slot has passed — an early escape hatch is a free option for the swapper, priced at zero, and a sophisticated actor would use Jitter purely to acquire it.

**Reentrancy.** `_beforeSwap` MUST bypass the gate when `sender == address(this)`, or the settlement swap will re-enter and commit itself recursively. `afterSwap` should still update the observation accumulators for the hook's own swap — it is real flow.

---

## 5. Parameter derivation

Parameters are computed on-chain from `σ_b`. They are not constants and MUST NOT be hardcoded. "Where did that number come from" is the most likely hostile question, and the answer is a closed form.

### 5.1 Symbols

| Symbol | Meaning | Source |
|---|---|---|
| `δ` | Price impact of this swap (bps) | Pool state + swap size |
| `σ_b` | Per-block volatility (bps) | `sqrt(ewmaVar)` |
| `f` | Pool fee, one side (bps) | `key.fee` |
| `K` | Commit-to-target blocks | Constant, ≥ 2 |
| `W` | Randomisation window (blocks) | Derived |
| `κ` | Victim slippage slack ratio | Assumed 0.5 |
| `λ` | Swapper risk aversion | Assumed 1.0 |
| `z` | Band confidence multiplier | Assumed 2.0 |

### 5.2 Sandwich profit

Under a linear-impact model, an attacker's gross profit equals the price move it induces, and its cost is the round-trip fee on its own leg:

```
S / V = κ · (δ − 2f)
```

Sandwiching requires `δ > 2f`. That is the floor beneath every other threshold.

### 5.3 Window

Lower bound — speculative pre-positioning across `W` blocks must lose money:

```
W > 1 + (δ − 2f) / (2f + σ_b)
```

Upper bound — the swapper's wait risk must stay under the MEV avoided. Wait `d = K + U`, `U ~ Uniform{0..W−1}`, so `Var[Δln P] = σ_b²·E[d]`:

```
W < 2 · [ ( κ(δ − 2f) / (λ σ_b) )² − K ] + 1
```

Attacker cost grows linearly in `W`; swapper cost grows as `√W`. The window always opens once `δ` is large enough — that asymmetry is why the design works at all, and it is the one line to say if a judge asks for intuition.

```
W = clamp( floor(upper bound), 4, 32 )
```

### 5.4 Gate threshold and band

```
δ_min = 2f + (λ σ_b / κ) · sqrt(K + (W−1)/2)
b     = z · σ_b · sqrt(K + W − 1)          and require b ≤ δ
```

The band must be wide enough that honest drift does not trigger spurious reverts (`z = 2` ≈ 95%) and tight enough that a sandwich inside it is unprofitable (`b ≤ δ`).

**Two independent conditions converge.** At `σ_ann ≈ 100%`, `W = 8`: the delay-is-worth-it threshold gives `δ_min ≈ 39 bps`, and band feasibility gives `δ ≥ 37 bps`. Not a coincidence — both compare `δ` against `σ_b√d`. Put this on a slide.

### 5.5 Reference values

Per-block sigma from annualised, 12s blocks (`√(2.628×10⁶)` blocks/year):

| σ annual | 40% | 60% | 80% | 100% | 150% |
|---|---|---|---|---|---|
| σ_b | 2.47 bps | 3.70 bps | 4.93 bps | **6.17 bps** | 9.25 bps |

Feasible `W` at `σ_b = 6.17`, `f = 5`, `κ = 0.5`, `λ = 1`, `K = 2`:

| δ | lower | upper | feasible |
|---|---|---|---|
| 20 bps | 1.6 | — | **empty** |
| 30 bps | 2.2 | 2.3 | marginal |
| 50 bps | 3.5 | 18.0 | 4 – 18 |
| 100 bps | 6.6 | 103.4 | 7 – 103 |

Recommended operating point for the demo pool:

```
K = 2 ; W = 8 ; gate δ ≥ 50 bps ; band b = 45 bps ; premium ≈ 17 bps (LP 13.6 / settler 3.4)
```

`δ ≥ 50` rather than `39` deliberately: at exactly `δ_min` the admissible premium range collapses to zero width. Leave ~30% headroom.

### 5.6 Assumptions that are not derived

`κ` and `λ` are behavioural, not pool state. `κ` can be estimated offline from historical `amountOutMinimum` values. `λ` cannot be measured on-chain at all.

**Both MUST be declared as assumptions in the README and on the slide, with a sensitivity analysis.** Presenting them as computed would be the one dishonest move in an otherwise honest deck, and it is exactly the kind of thing a careful judge finds.

### 5.7 Fixed-point math

Square roots and the ratio in `efficiency` need care. Use `FullMath.mulDiv` for all ratios, and a Babylonian `sqrt` on a Q64.64 representation. Bound every intermediate: `σ_b` in ticks fits comfortably in `uint64`, but `(κ(δ−2f)/(λσ_b))²` can overflow if `σ_b` is near zero. Clamp `σ_b ≥ 1` before dividing.

---

## 6. Architecture

```
src/
  JitterHook.sol              core hook: gate, commit, settle, donate
  observation/
    PoolObservation.sol       tick accumulators, EWMA, efficiency
  params/
    JitterMath.sol            W, δ_min, b, premium — pure functions
  entropy/
    IJitterEntropy.sol
    BlockhashEntropy.sol      Sepolia / L1
    PythEntropy.sol           Unichain
  SandwichBot.sol             adversary (test-only, shipped for reproducibility)
test/
  SandwichComparison.t.sol    baseline / AsyncSwap / Jitter
  JitterMath.t.sol            fuzz the closed forms
  JitterAccounting.t.sol      settle/take invariants
  JitterObservation.t.sol     EWMA and efficiency behaviour
script/
  DeploySepolia.s.sol
  DeployUnichain.s.sol
sim/
  backtest.py                 historical replay for C7
```

`JitterMath` MUST be a pure library with no storage reads. Every formula in §5 is then independently fuzzable against a reference implementation, which is what makes claim C6 measurable rather than asserted.

**Hook permissions:** `beforeSwap`, `beforeSwapReturnDelta`, `afterSwap`, `afterInitialize`. Not `afterSwapReturnDelta` — the donate happens inside the settlement unlock, not through a swap delta.

---

## 7. Threat model

| # | Attack | Mitigation | Verified by |
|---|---|---|---|
| T1 | Compute the slot at commit | Entropy does not exist until `targetBlock` | C1 test |
| T2 | Proposer biases the draw | `K ≥ 2`; bias bounded to ~1 bit | Documented, not eliminated |
| T3 | Pre-position across all `W` blocks | Unwind cost per miss exceeds `S/W` | C2 test |
| T4 | Sandwich the settlement transaction | Exact-slot requirement + price band | C3 test |
| T5 | Attacker settles inside its own bundle | Band caps extraction below its own fee | C3 test |
| T6 | Settler censors settlement | Cancellation returns input after grace | Cancellation test |
| T7 | Griefing: push price out of band to force revert | Attacker pays impact and gains nothing | Fuzz test |
| T8 | Free-option abuse via early cancel | Cancellation only after the slot has passed | Unit test |
| T9 | Recursive commit on the settle swap | `sender == address(this)` bypass | Unit test |
| T10 | Stranded funds via router-as-owner | Beneficiary required in `hookData` | Unit test |
| T11 | Entropy expiry past 256 blocks | `W + grace < 256`, cancellation path | Unit test |
| T12 | Gate fires on unseeded EWMA | Warm-up counter | Unit test |

**T7 deserves a design decision, not just a test.** Reverting on a band breach means an attacker can push price to block someone's settlement. The alternative — fill at the band edge and absorb the excess into the premium pool — is strictly better for swapper experience and removes the griefing vector, at the cost of more complex accounting. Ship revert first; treat edge-fill as the stretch.

---

## 8. Deliverables

Ordered by **risk retired per unit of work**, not by narrative order. The v4 accounting spike comes first because it is the only item that can sink the project, and the adversary harness gets real time because it is the demo.

Every deliverable states an exit gate. Do not begin the next until the gate is green.

---

### D0 — Scaffold and accounting spike
**Scope.** Foundry repo, v4 dependencies pinned, hook address mining working. A hook that gates on size alone, absorbs the input via `beforeSwapReturnDelta`, and settles it **in the same transaction** with zero delay.

**Why first.** `CurrencyNotSettled` and the `unlock`/`settle`/`take` dance is the single highest-probability schedule killer. Prior art reports losing significant time here. Everything else in this document is arithmetic by comparison.

**Exit gate.** A large swap round-trips through the hook and back to the swapper with correct balances, no revert, gas measured and recorded.

**Fallback.** If delta accounting resists after a reasonable spike, switch to ERC-6909 claim tokens as the custody primitive — commit mints a claim, settle burns it. This splits the flow into two independent legs and removes the hardest part of the problem. The mechanism and the story are unchanged.

---

### D1 — Commit and custody
**Scope.** `Commit` struct, storage, `Committed` event, ERC-6909 custody, beneficiary extraction from `hookData` with a revert on absence, cancellation after grace.

**Exit gate.** Commit and cancel round-trip returns the exact input to the beneficiary. T10 and T8 tests pass.

---

### D2 — Two-phase settlement, fixed delay
**Scope.** Split commit from settlement. `settle(id)` with a constant delay. Expiry handling.

**Exit gate.** Settlement at the correct block succeeds; too early and too late both revert. Balances reconcile to the D0 baseline within fee tolerance.

---

### D3 — Uncomputable slot ★
**Scope.** `IJitterEntropy`, `BlockhashEntropy`, `executionSlot`, `K ≥ 2` enforcement, the 256-block constraint, exact-slot settlement (`==`, not `>=`).

**Why starred.** This is the first deliverable at which the project's central claim is true. From here on, every subsequent deliverable is additive — the project is demoable even if everything after this slips.

**Exit gate.** C1 test passes: `executionSlot` reverts before `targetBlock`, returns a value in `[targetBlock, targetBlock+W)` after, and the value is not derivable from any commit-time state. Settlement outside the exact slot reverts.

---

### D4 — Observation layer
**Scope.** `PoolObservation`: per-block tick accumulators, three EWMAs, `σ_b` and `efficiency` getters, warm-up counter.

**Exit gate.** Synthetic tick sequences produce expected σ and efficiency. A pure-trend sequence yields efficiency → 1; a mean-reverting sequence yields efficiency → 0. T12 passes.

---

### D5 — Adaptive parameters
**Scope.** `JitterMath` as a pure library. `W`, `δ_min`, `b`, `premium` from §5. Gate wired to all six conditions in §4.2.

**Exit gate.** C6 test passes: fuzzed inputs to the Solidity implementation match a Python reference within rounding tolerance. Trending regimes do not fire the gate.

---

### D6 — Price band ★
**Scope.** Band snapshot at commit, enforcement at settlement, `b ≤ δ` feasibility check in the gate.

**Why starred.** This is what makes the disproof of prior art's "cannot be solved at the contract level" true. Without D6 we have a better random number; with D6 we have an answer.

**Exit gate.** C3 test passes. T7 fuzz shows the griefer loses money.

---

### D7 — Premium and donate
**Scope.** Premium computation, 80/20 split, `donate()` inside the settlement unlock, bounty to `msg.sender`.

**Exit gate.** C5 test passes: in-range LP fee growth increases in the same transaction as settlement; the settler's balance increases by exactly the bounty; the two sum to the premium.

---

### D8 — Adversary harness ★
**Scope.** `SandwichBot` with both attack modes. Three pools — baseline, AsyncSwapHook, Jitter — one victim swap, one attacker. All six comparative tests.

**Why starred.** A live adversary that loses is worth more than any simulated yield curve. This is the demo, and it is the deliverable most likely to be under-budgeted.

**Exit gate.** C2 and C4 pass. Console output shows attacker P&L crossing zero exactly once, between the AsyncSwap pool and the Jitter pool.

**Note.** The AsyncSwap half of this harness has no dependency on Jitter. It can run the moment D0 is done, and it alone produces three publishable numbers.

---

### D9 — Portability
**Scope.** `PythEntropy` adapter, Unichain Sepolia deployment, per-venue trust-model documentation.

**Exit gate.** Same test suite green against both adapters. Both contracts verified on their explorers.

**Tradeable.** If schedule bites, cut to a documented interface plus an unshipped adapter. The architectural claim survives; only the deployment badge is lost.

---

### D10 — Simulation
**Scope.** `backtest.py` replaying historical ETH/USDC tick data through the gate. Output: how often the gate fires by regime, and delay outcomes under mean-reversion versus trend.

**Exit gate.** C7 has evidence at the **Simulated** tier. If D10 does not land, the corresponding slide is demoted to **Hypothesis** — it is never left showing "Simulated" with nothing behind it.

---

### D11 — Demo assets
**Scope.** Deck (13 slides, already drafted), demo video, README with the assumptions from §5.6 stated plainly, verified deployments, private disclosure of prior-art issue (c) sent.

**Exit gate.** A stranger can read the README and reproduce the comparative test.

---

## 9. Test plan

**Unit.** Every threat in §7 has a named test. Every formula in §5 is fuzzed against a reference.

**Invariants** (stateful fuzzing, run over random commit/settle/cancel sequences):

- `I1` The hook never holds a net token balance outside an unlock.
- `I2` Every commit terminates in exactly one of settled or cancelled.
- `I3` `premium == LP share + settler share`, always.
- `I4` No commit settles outside `[targetBlock, targetBlock + W)`.
- `I5` A cancelled commit returns exactly `amountIn`.

**Comparative.** §8 D8. This is the one suite whose console output goes on screen.

**Gas.** Record commit, settle and passthrough gas at D0 and again at D8. A passthrough swap should cost close to an unhooked swap; if it does not, the gate is doing too much work in the hot path.

---

## 10. Demo Day script

Ninety seconds of structure, then the demo.

1. **The bind.** Private RPC protects the user and starves the pool. A pool that publishes its timing stays attackable. *(§1)*
2. **Standing on prior art.** Three cohorts shipped randomised delay. AsyncSwapHook documented a limitation and concluded it was unsolvable in-contract. *(§2)*
3. **The disproof.** It is solvable, with two things: an exact slot from entropy that does not exist at commit, and a band derived from the pool's own volatility. *(§4.4, §4.5)*
4. **The demo.** Baseline: the bot profits. AsyncSwap: the bot still profits, atomically, and collects the executor fee. Jitter: the bot loses money. *(D8)*
5. **The LP side.** `donate()` fires in the same transaction; in-range fee growth moves. *(D7)*
6. **What we did not measure.** LP profitability is a hypothesis. Here is what measuring it would take. *(§2.1 C8)*

Close on point 6. Judges see fabricated APR uplift constantly; drawing your own evidence boundary is the differentiator.

---

## 11. Open questions

| # | Question | Needed by | Default if unresolved |
|---|---|---|---|
| Q1 | Band breach: revert or edge-fill? | D6 | Revert |
| Q2 | Is 80/20 the right split? | D7 | 80/20, flagged as unvalidated |
| Q3 | `λ` and `κ` calibration | D11 | Declared assumption + sensitivity table |
| Q4 | Should `W` be per-pool configurable? | D5 | No — derived only, fewer knobs is the argument |
| Q5 | Multi-commit settlement in one slot | Post-cohort | Out of scope |

---

## 12. Risks

| Risk | Impact | Mitigation |
|---|---|---|
| v4 delta accounting consumes the schedule | Fatal | D0 first; ERC-6909 fallback pre-planned |
| D8 under-budgeted, demo is a slide not a run | Severe | D8 is starred; AsyncSwap half runs from D0 |
| A judge knows the hook directory and reads us as derivative | Severe | Cite prior art in slide 3, unprompted |
| `σ_b` is noisy on a low-flow testnet pool | Moderate | Seed the pool with scripted flow before the demo |
| Overclaiming C8 under stage pressure | Reputational | Point 6 of §10 is scripted, not improvised |
| Pyth adapter blocks on unfamiliar API | Low | D9 is explicitly tradeable |

---

## Appendix A — References

- `TheOnma/async-swap-hook` — prior art, Sepolia `0x3874c14783b5D30f52972D0D6cAa09d04A0D4088`
- Atrium Academy UHI Hook Directory — 606 parsed entries, landscape basis for §2
- Uniswap v4 core: `StateLibrary`, `FullMath`, `FixedPoint96`, `CurrencySettler`
- Pyth Entropy v2 — chainlist and `requestV2` semantics

## Appendix B — Notes for the implementing engineer

Four things that will cost time if learned the hard way.

1. **`sender` in `_beforeSwap` is the router.** This is the prior-art fund-loss bug. Beneficiary comes from `hookData` or the call reverts.
2. **`blockhash` returns zero for the current block and for anything older than 256.** Both cases must be handled explicitly; neither is a valid slot.
3. **The settlement swap re-enters `beforeSwap`.** Bypass the gate on `sender == address(this)` or it commits itself recursively.
4. **`donate()` must happen inside the unlock.** Calling it outside will revert on the currency delta.

Anything in §4 or §5 that seems arbitrary has a derivation behind it. Ask before changing a constant — several of them are load-bearing for a public claim.
