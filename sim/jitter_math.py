"""PRD §5 closed-form reference (floats).

κ, λ, z are declared assumptions — not derived from pool state.
Integer Solidity results are allowed ±1 bp / ±1 block of these values.
"""

from __future__ import annotations

import json
import math
import sys

KAPPA = 0.5
LAMBDA = 1.0
Z = 2.0
K_MIN = 2
W_MIN = 4
W_MAX = 32
BPS_DENOM = 10_000
LP_SHARE_BPS = 8_000
SETTLER_SHARE_BPS = 2_000
# PRD §5.5: 12s blocks, √(2.628×10⁶) blocks/year.
BLOCKS_PER_YEAR = 2_628_000


def fee_pips_to_bps(fee_pips: int) -> int:
    return int(fee_pips) // 100


def _sigma(sigma_bps: float) -> float:
    return max(float(sigma_bps), 1.0)


def window_lower(delta_bps: float, fee_bps: float, sigma_bps: float) -> int:
    """floor(1 + (δ − 2f) / (2f + σ_b)). 0 when δ < 2f (underflow / no sandwich)."""
    two_f = 2.0 * fee_bps
    if delta_bps < two_f:
        return 0
    return math.floor(1.0 + (delta_bps - two_f) / (two_f + _sigma(sigma_bps)))


def window_upper(delta_bps: float, fee_bps: float, sigma_bps: float, k: int) -> int:
    """floor(2 * [(κ(δ−2f)/(λ σ_b))² − K] + 1). 0 when the bracket is negative."""
    two_f = 2.0 * fee_bps
    if delta_bps <= two_f:
        return 0
    ratio = KAPPA * (delta_bps - two_f) / (LAMBDA * _sigma(sigma_bps))
    bracket = ratio * ratio - k
    if bracket < 0:
        return 0
    return math.floor(2.0 * bracket + 1.0)


def window(delta_bps: float, fee_bps: float, sigma_bps: float, k: int) -> int:
    """clamp(floor(upper), 4, 32), or 0 when the window is empty / below W_MIN."""
    upper = window_upper(delta_bps, fee_bps, sigma_bps, k)
    lower = window_lower(delta_bps, fee_bps, sigma_bps)
    chosen = min(max(upper, W_MIN), W_MAX)
    if upper < W_MIN or chosen < lower:
        return 0
    return chosen


def delta_min_bps(fee_bps: float, sigma_bps: float, k: int, w: int) -> float:
    if w == 0:
        return 0.0
    return 2.0 * fee_bps + (LAMBDA * _sigma(sigma_bps) / KAPPA) * math.sqrt(
        k + (w - 1) / 2.0
    )


def band_bps(sigma_bps: float, k: int, w: int) -> float:
    if w == 0:
        return 0.0
    return Z * _sigma(sigma_bps) * math.sqrt(k + w - 1)


def premium_bps(sigma_bps: float, k: int, w: int) -> float:
    if w == 0:
        return 0.0
    return LAMBDA * _sigma(sigma_bps) * math.sqrt(k + (w - 1) / 2.0)


def lp_share(premium_amount: int) -> int:
    return premium_amount * LP_SHARE_BPS // BPS_DENOM


def settler_share(premium_amount: int) -> int:
    return premium_amount - lp_share(premium_amount)


def sigma_bps_from_annual(annual_bps: float) -> float:
    return float(annual_bps) / math.sqrt(BLOCKS_PER_YEAR)


def _round_bps(x: float) -> int:
    return int(math.floor(x + 0.5))


def _vector(delta, fee, sigma, k, w):
    return {
        "deltaBps": int(delta),
        "feeBps": int(fee),
        "sigmaX100": _round_bps(sigma * 100.0),
        "K": int(k),
        "W": int(w),
        "windowLower": window_lower(delta, fee, sigma),
        "windowUpper": window_upper(delta, fee, sigma, k),
        "window": window(delta, fee, sigma, k),
        "deltaMinBps": _round_bps(delta_min_bps(fee, sigma, k, w)),
        "bandBps": _round_bps(band_bps(sigma, k, w)),
        "premiumBps": _round_bps(premium_bps(sigma, k, w)),
    }


def reference_vectors():
    """Twenty closed-form vectors covering the PRD table and nearby edges."""
    s617 = 6.17
    cases = [
        (20, 5, s617, 2, 8),
        (30, 5, s617, 2, 8),
        (50, 5, s617, 2, 8),
        (100, 5, s617, 2, 8),
        (50, 5, s617, 2, 12),
        (50, 5, 2.47, 2, 8),
        (50, 5, 3.70, 2, 8),
        (50, 5, 4.93, 2, 8),
        (50, 5, 9.25, 2, 8),
        (100, 30, s617, 2, 8),
        (20, 1, s617, 2, 8),
        (50, 5, s617, 3, 8),
        (50, 5, s617, 2, 4),
        (100, 5, s617, 2, 32),
        (10, 5, s617, 2, 8),
        (11, 5, s617, 2, 8),
        (50, 5, 1.0, 2, 8),
        (200, 5, 20.0, 2, 8),
        (50, 0, s617, 2, 8),
        (80, 5, s617, 4, 16),
    ]
    return [_vector(*c) for c in cases]


def vectors_as_columns(rows=None):
    rows = rows if rows is not None else reference_vectors()
    keys = [
        "deltaBps",
        "feeBps",
        "sigmaX100",
        "K",
        "W",
        "windowLower",
        "windowUpper",
        "window",
        "deltaMinBps",
        "bandBps",
        "premiumBps",
    ]
    return {k: [r[k] for r in rows] for k in keys}


def dump_vectors(path=None):
    payload = vectors_as_columns()
    payload["n"] = len(payload["deltaBps"])
    text = json.dumps(payload, indent=2)
    if path:
        with open(path, "w", encoding="utf-8") as f:
            f.write(text)
            f.write("\n")
    return text


if __name__ == "__main__":
    out = sys.argv[1] if len(sys.argv) > 1 else None
    print(dump_vectors(out))
