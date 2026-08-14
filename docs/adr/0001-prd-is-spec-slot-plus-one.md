# PRD is the spec; slot is target + 1 + (H mod W)

Jitter_PRD.md is the product spec. CONTEXT.md is the glossary and is aligned to it.

The PRD writes `executionSlot = target + (H mod W)` and also says entropy is first readable at block `target + 1` because `blockhash(target)` is zero in block `target`. Those two statements cannot both be true when `H % W == 0`: the only legal settle block would already be unreadable, and exact-slot settlement (`block.number == slot`) would make that Commit unsettleable.

We implement `target + 1 + (H mod W)`, so the slot always lands in `[target+1, target+W]` where the hash exists. Exact-slot settlement and the 256-block `blockhash` cap are unchanged.
