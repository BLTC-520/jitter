# Jitter

A Uniswap v4 hook that absorbs a large exact-input swap at commit and later settles it at a slot that cannot be computed until after commit is irreversible, paying in-range LPs a premium for the wait.

## Language

### Flow

**Pass-through**:
An exact-input swap that fails any gate condition and runs as the native v4 swap.
_Avoid_: unprotected swap, normal swap, sync swap

**Protected swap**:
An exact-input swap that meets every gate condition and is absorbed as a Commit.
_Avoid_: delayed swap, async swap, gated swap

**Commit**:
The moment a Protected swap is absorbed: input becomes hook-held ERC-6909 claims and a Commit record is created.
_Avoid_: enqueue, lock, deposit, order

**Settle**:
Permissionless execution of a Pending Commit in its exact Slot: the real swap runs, the band is checked, premium and bounty are paid, output goes to the Beneficiary.
_Avoid_: execute, fill, harvest

**Cancel**:
Return of the full absorbed input to the Beneficiary after the Slot has passed unused, or after entropy is permanently unreadable.
_Avoid_: refund, withdraw, emergency exit

### Commit

**Commit**:
A deferred exact-input swap whose input is held by the hook until the Commit is Settled or Cancelled.
_Avoid_: intent, ticket, order

**Beneficiary**:
The address entitled to a Commit's output or cancellation. Taken from `hookData`. Never the router. Never a default.
_Avoid_: owner, user, sender, trader, msg.sender

**Pending**:
A Commit that has been recorded and is not yet Settled or Cancelled. A reverted settle leaves the Commit Pending.
_Avoid_: queued, locked, failed, partial

**Settled**:
A terminal Commit state. Input was consumed by the real swap. Output after premium and bounty belongs to the Beneficiary.

**Cancelled**:
A terminal Commit state. The Beneficiary received the full absorbed input. Premium and bounty are zero.

### Timing

**Target**:
The future Ethereum block whose hash is the entropy source. Stored at Commit as `block.number + K`, with `K >= 2` so the hash does not exist yet.
_Avoid_: slot, epoch, reveal

**Entropy**:
The value that selects the Slot. On L1, `blockhash(target)` once that hash exists and is non-zero. On Unichain, the Pyth Entropy v2 reveal for this Commit.
_Avoid_: seed, prevrandao

**Window**:
The width, in blocks, of possible Slots. Snapshotted at Commit. `K + window + grace < 256` so L1 `blockhash` is still available at the last cancellable block.
_Avoid_: delay, range, L2 block

**Slot**:
The single block at which a Commit may be settled: `target + 1 + (entropy % window)`. The `+ 1` exists because `blockhash(target)` is zero in block `target` itself. Not stored at Commit. Settlement requires `block.number == slot`, not a lower bound.
_Avoid_: execution window, reveal, validAfter

**Corridor**:
The pair of pool-state conditions that must hold for a swap to be Protected: per-block volatility at or above `σ_min`, and efficiency below `ε_max`.
_Avoid_: vol cap, interrupt, circuit breaker

**Efficiency**:
`ewmaNet / ewmaAbs` of per-block tick movement. Near 1 is a trend; near 0 is chop.

### Value

**Premium**:
Value taken from the swapper at a successful Settle, split 80/20 between in-range LPs (`donate`) and the settler bounty.
_Avoid_: fee, rebate, recapture

**Bounty**:
The 20% settler share of the Premium, paid to `msg.sender` of `settle`.
_Avoid_: tip, keeper reward, gas refund, executor fee

**Band**:
The fill-price interval `[P0(1-b), P0(1+b)]` snapshotted at Commit. A fill outside the Band reverts. Edge-fill is a later stretch, not the first ship.
_Avoid_: TWAP bound, slippage
