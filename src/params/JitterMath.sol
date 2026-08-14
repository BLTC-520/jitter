// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {FullMath} from "v4-core/libraries/FullMath.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {SqrtPriceMath} from "v4-core/libraries/SqrtPriceMath.sol";

/// @notice Pure closed-form helpers. No storage. Every §5 formula lives here so
///         C6 can fuzz this library against a Python reference.
library JitterMath {
    uint256 internal constant BPS = 10_000;
    uint256 internal constant BPS_DENOM = 10_000;
    uint256 internal constant WAD = 1e18;

    /// @dev Assumed victim slippage slack (PRD §5.6). 0.5 in WAD.
    uint256 internal constant KAPPA = 5e17;
    /// @dev Assumed swapper risk aversion (PRD §5.6). 1.0 in WAD.
    uint256 internal constant LAMBDA = 1e18;
    /// @dev Assumed band confidence multiplier (PRD §5.6). 2.0 in WAD.
    uint256 internal constant Z = 2e18;

    uint256 internal constant K_MIN = 2;
    uint256 internal constant W_MIN = 4;
    uint256 internal constant W_MAX = 32;

    uint256 internal constant LP_SHARE_BPS = 8_000;
    uint256 internal constant SETTLER_SHARE_BPS = 2_000;
    /// @dev 12s blocks, PRD §5.5: √(2.628×10⁶) blocks/year.
    uint256 internal constant BLOCKS_PER_YEAR = 2_628_000;

    /// @notice Price impact of an exact-input size against current depth, in bps.
    ///         One tick is one basis point of log-price, so `|Δtick|` is `δ`.
    function priceImpactBps(uint160 sqrtPriceX96, uint128 liquidity, uint256 amountIn, bool zeroForOne)
        internal
        pure
        returns (uint256)
    {
        if (liquidity == 0 || amountIn == 0) return 0;

        uint160 next = SqrtPriceMath.getNextSqrtPriceFromInput(sqrtPriceX96, liquidity, amountIn, zeroForOne);
        if (next == sqrtPriceX96) return 0;

        int24 tick0 = TickMath.getTickAtSqrtPrice(sqrtPriceX96);
        int24 tick1 = TickMath.getTickAtSqrtPrice(next);
        return uint256(int256(tick0 > tick1 ? tick0 - tick1 : tick1 - tick0));
    }

    /// @notice Babylonian integer square root. Used by later deliverables for `σ_b`.
    function sqrt(uint256 x) internal pure returns (uint256 z) {
        if (x == 0) return 0;
        uint256 xx = x;
        uint256 r = 1;
        if (xx >= 0x100000000000000000000000000000000) {
            xx >>= 128;
            r <<= 64;
        }
        if (xx >= 0x10000000000000000) {
            xx >>= 64;
            r <<= 32;
        }
        if (xx >= 0x100000000) {
            xx >>= 32;
            r <<= 16;
        }
        if (xx >= 0x10000) {
            xx >>= 16;
            r <<= 8;
        }
        if (xx >= 0x100) {
            xx >>= 8;
            r <<= 4;
        }
        if (xx >= 0x10) {
            xx >>= 4;
            r <<= 2;
        }
        if (xx >= 0x8) r <<= 1;
        r = (r + x / r) >> 1;
        r = (r + x / r) >> 1;
        r = (r + x / r) >> 1;
        r = (r + x / r) >> 1;
        r = (r + x / r) >> 1;
        r = (r + x / r) >> 1;
        r = (r + x / r) >> 1;
        uint256 r1 = x / r;
        return r < r1 ? r : r1;
    }

    /// @dev Placeholder so D5 can extend without moving the file. FullMath is
    ///      imported now so every later ratio uses the same 512-bit path.
    function mulDiv(uint256 a, uint256 b, uint256 denominator) internal pure returns (uint256) {
        return FullMath.mulDiv(a, b, denominator);
    }

    /// @notice Uniswap `PoolKey.fee` is hundredths of a bip (3000 = 0.30% = 30 bps).
    function feePipsToBps(uint24 feePips) internal pure returns (uint256) {
        return uint256(feePips) / 100;
    }

    /// @notice Per-block σ in WAD-bps from annualised integer bps (12s blocks).
    function sigmaBpsFromAnnual(uint256 annualBps) internal pure returns (uint256) {
        uint256 sqrtBlocksX9 = sqrt(BLOCKS_PER_YEAR * WAD);
        return mulDiv(annualBps, WAD * 1e9, sqrtBlocksX9);
    }

    /// @notice floor(1 + (δ − 2f) / (2f + σ_b)). `sigmaBps` is WAD-bps (1 bp = 1e18);
    ///         values in `[1, 10000]` are treated as integer bps. σ_b is clamped to ≥ 1 bp.
    function windowLower(uint256 deltaBps, uint256 feeBps, uint256 sigmaBps) internal pure returns (uint256) {
        uint256 twoF = feeBps * 2;
        if (deltaBps < twoF) return 0;
        uint256 sigma = _sigmaWad(sigmaBps);
        uint256 denom = twoF * WAD + sigma;
        return 1 + mulDiv(deltaBps - twoF, WAD, denom);
    }

    /// @notice floor(2·[(κ(δ−2f)/(λ σ_b))² − K] + 1). Empty (0) when the bracket is negative.
    function windowUpper(uint256 deltaBps, uint256 feeBps, uint256 sigmaBps, uint256 K)
        internal
        pure
        returns (uint256)
    {
        uint256 twoF = feeBps * 2;
        if (deltaBps <= twoF) return 0;
        uint256 sigma = _sigmaWad(sigmaBps);
        uint256 ratioWad = mulDiv(KAPPA * WAD, deltaBps - twoF, sigma);
        ratioWad = mulDiv(ratioWad, WAD, LAMBDA);
        uint256 ratioSqWad = mulDiv(ratioWad, ratioWad, WAD);
        uint256 kWad = K * WAD;
        if (ratioSqWad < kWad) return 0;
        return mulDiv(ratioSqWad - kWad, 2, WAD) + 1;
    }

    /// @notice Chosen W = clamp(floor(upper), 4, 32). 0 when the gate must not fire.
    function window(uint256 deltaBps, uint256 feeBps, uint256 sigmaBps, uint256 K) internal pure returns (uint256) {
        uint256 upper = windowUpper(deltaBps, feeBps, sigmaBps, K);
        uint256 lower = windowLower(deltaBps, feeBps, sigmaBps);
        uint256 w = upper > W_MAX ? W_MAX : upper;
        if (upper < W_MIN || w < lower) return 0;
        return w;
    }

    /// @notice δ_min = 2f + (λ σ_b / κ) · sqrt(K + (W−1)/2), integer bps.
    function deltaMinBps(uint256 feeBps, uint256 sigmaBps, uint256 K, uint256 W) internal pure returns (uint256) {
        if (W == 0) return 0;
        uint256 riskWad = mulDiv(_lambdaOverKappaSigma(_sigmaWad(sigmaBps)), _sqrtHalfWaitWad(K, W), WAD);
        return 2 * feeBps + _roundWad(riskWad);
    }

    /// @notice b = z · σ_b · sqrt(K + W − 1), integer bps.
    function bandBps(uint256 sigmaBps, uint256 K, uint256 W) internal pure returns (uint256) {
        if (W == 0) return 0;
        uint256 sqrtTermWad = sqrt(mulDiv(K + W - 1, WAD * WAD, 1));
        uint256 bandWad = mulDiv(mulDiv(Z, _sigmaWad(sigmaBps), WAD), sqrtTermWad, WAD);
        return _roundWad(bandWad);
    }

    /// @notice p = λ · σ_b · sqrt(K + (W−1)/2), integer bps of amountIn.
    function premiumBps(uint256 sigmaBps, uint256 K, uint256 W) internal pure returns (uint256) {
        if (W == 0) return 0;
        uint256 premWad = mulDiv(mulDiv(LAMBDA, _sigmaWad(sigmaBps), WAD), _sqrtHalfWaitWad(K, W), WAD);
        return _roundWad(premWad);
    }

    function lpShare(uint256 premiumAmount) internal pure returns (uint256) {
        return mulDiv(premiumAmount, LP_SHARE_BPS, BPS_DENOM);
    }

    function settlerShare(uint256 premiumAmount) internal pure returns (uint256) {
        return premiumAmount - lpShare(premiumAmount);
    }

    /// @dev Integer bps in [0, 10000] scale to WAD; already-WAD values pass through. Floor is 1 bp.
    function _sigmaWad(uint256 sigmaBps) private pure returns (uint256 wad) {
        wad = sigmaBps <= BPS_DENOM ? sigmaBps * WAD : sigmaBps;
        if (wad < WAD) wad = WAD;
    }

    function _roundWad(uint256 xWad) private pure returns (uint256) {
        return (xWad + WAD / 2) / WAD;
    }

    function _lambdaOverKappaSigma(uint256 sigmaWad) private pure returns (uint256) {
        return mulDiv(LAMBDA, sigmaWad, KAPPA);
    }

    /// @dev WAD-scaled sqrt(K + (W−1)/2).
    function _sqrtHalfWaitWad(uint256 K, uint256 W) private pure returns (uint256) {
        return sqrt(mulDiv(2 * K + W - 1, WAD * WAD, 2));
    }
}
