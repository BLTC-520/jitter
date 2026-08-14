// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {stdJson} from "forge-std/StdJson.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {SqrtPriceMath} from "v4-core/libraries/SqrtPriceMath.sol";

import {JitterMath} from "../src/params/JitterMath.sol";

contract JitterMathTest is Test {
    using stdJson for string;

    /// @dev PRD §5.5 reference σ_b = 6.17 bps as WAD-bps.
    uint256 internal constant SIGMA_617 = 617e16;

    function test_priceImpactBps_zeroInputs() public pure {
        uint160 p = TickMath.getSqrtPriceAtTick(0);
        assertEq(JitterMath.priceImpactBps(p, 0, 1e18, true), 0);
        assertEq(JitterMath.priceImpactBps(p, 1e18, 0, true), 0);
    }

    function test_priceImpactBps_matchesTickMove() public pure {
        uint160 sqrtP = TickMath.getSqrtPriceAtTick(0);
        uint128 L = 1e22;
        uint256 amountIn = 5 ether;

        uint256 got = JitterMath.priceImpactBps(sqrtP, L, amountIn, true);
        uint160 next = SqrtPriceMath.getNextSqrtPriceFromInput(sqrtP, L, amountIn, true);
        uint256 expect = uint256(int256(TickMath.getTickAtSqrtPrice(sqrtP) - TickMath.getTickAtSqrtPrice(next)));
        assertEq(got, expect);
        assertGt(got, 0);
    }

    function test_sqrt_knownValues() public pure {
        assertEq(JitterMath.sqrt(0), 0);
        assertEq(JitterMath.sqrt(1), 1);
        assertEq(JitterMath.sqrt(4), 2);
        assertEq(JitterMath.sqrt(9), 3);
        assertEq(JitterMath.sqrt(10), 3);
        assertEq(JitterMath.sqrt(1e18), 1e9);
    }

    function testFuzz_sqrt_squaredWithinOne(uint128 x) public pure {
        uint256 r = JitterMath.sqrt(x);
        assertLe(r * r, uint256(x));
        if (r < type(uint128).max) {
            assertGt((r + 1) * (r + 1), uint256(x));
        }
    }

    function test_constants_areDeclaredAssumptions() public pure {
        assertEq(JitterMath.KAPPA, 5e17);
        assertEq(JitterMath.LAMBDA, 1e18);
        assertEq(JitterMath.Z, 2e18);
        assertEq(JitterMath.K_MIN, 2);
        assertEq(JitterMath.W_MIN, 4);
        assertEq(JitterMath.W_MAX, 32);
        assertEq(JitterMath.BPS_DENOM, 10_000);
    }

    function test_feePipsToBps() public pure {
        assertEq(JitterMath.feePipsToBps(3000), 30);
        assertEq(JitterMath.feePipsToBps(500), 5);
        assertEq(JitterMath.feePipsToBps(10000), 100);
        assertEq(JitterMath.feePipsToBps(0), 0);
    }

    function test_sigmaBpsFromAnnual_100pctMatchesPrd() public pure {
        uint256 got = JitterMath.sigmaBpsFromAnnual(10_000);
        assertApproxEqAbs(got, SIGMA_617, 2e16); // 6.17 bps ± 0.02
    }

    function test_prdTable_delta20_emptyWindow() public pure {
        assertEq(JitterMath.windowUpper(20, 5, SIGMA_617, 2), 0);
        assertEq(JitterMath.window(20, 5, SIGMA_617, 2), 0);
        assertApproxEqAbs(JitterMath.windowLower(20, 5, SIGMA_617), 2, 1);
    }

    function test_prdTable_delta50_window4to18() public pure {
        uint256 lo = JitterMath.windowLower(50, 5, SIGMA_617);
        uint256 hi = JitterMath.windowUpper(50, 5, SIGMA_617, 2);
        uint256 w = JitterMath.window(50, 5, SIGMA_617, 2);
        assertApproxEqAbs(lo, 4, 1);
        assertApproxEqAbs(hi, 18, 1);
        assertGe(w, 4);
        assertLe(w, 18);
        assertEq(w, 18);
    }

    function test_prdTable_delta100_clampedTo32() public pure {
        uint256 lo = JitterMath.windowLower(100, 5, SIGMA_617);
        uint256 hi = JitterMath.windowUpper(100, 5, SIGMA_617, 2);
        uint256 w = JitterMath.window(100, 5, SIGMA_617, 2);
        assertApproxEqAbs(lo, 7, 1);
        assertApproxEqAbs(hi, 103, 1);
        assertGe(w, 7);
        assertLe(w, 32);
        assertEq(w, 32);
    }

    function test_prd_recommendedOperatingPoint() public pure {
        // Closed form at W=8: δ_min ≈ 39, b ≈ 37, premium ≈ 14.
        // PRD §5.5 slide lists b=45 and premium≈17 — those match W=12.
        uint256 w = JitterMath.window(50, 5, SIGMA_617, 2);
        assertGe(w, 8);
        assertApproxEqAbs(JitterMath.deltaMinBps(5, SIGMA_617, 2, 8), 39, 1);
        assertApproxEqAbs(JitterMath.bandBps(SIGMA_617, 2, 8), 37, 1);
        assertApproxEqAbs(JitterMath.premiumBps(SIGMA_617, 2, 8), 14, 1);
        assertApproxEqAbs(JitterMath.bandBps(SIGMA_617, 2, 12), 45, 1);
        assertApproxEqAbs(JitterMath.premiumBps(SIGMA_617, 2, 12), 17, 1);
    }

    function test_shares_80_20() public pure {
        assertEq(JitterMath.lpShare(100), 80);
        assertEq(JitterMath.settlerShare(100), 20);
        assertEq(JitterMath.lpShare(1), 0);
        assertEq(JitterMath.settlerShare(1), 1);
        assertEq(JitterMath.lpShare(5) + JitterMath.settlerShare(5), 5);
    }

    function test_window_emptyWhenDeltaAtOrBelowTwoF() public pure {
        assertEq(JitterMath.window(10, 5, SIGMA_617, 2), 0);
        assertEq(JitterMath.window(9, 5, SIGMA_617, 2), 0);
        assertEq(JitterMath.windowUpper(10, 5, SIGMA_617, 2), 0);
    }

    function test_pythonReferenceVectors() public view {
        string memory json = vm.readFile("test/fixtures/jitter_math_vectors.json");
        uint256 n = json.readUint(".n");
        uint256[] memory deltaBps = json.readUintArray(".deltaBps");
        uint256[] memory feeBps = json.readUintArray(".feeBps");
        uint256[] memory sigmaX100 = json.readUintArray(".sigmaX100");
        uint256[] memory K = json.readUintArray(".K");
        uint256[] memory W = json.readUintArray(".W");
        uint256[] memory expLower = json.readUintArray(".windowLower");
        uint256[] memory expUpper = json.readUintArray(".windowUpper");
        uint256[] memory expWindow = json.readUintArray(".window");
        uint256[] memory expDmin = json.readUintArray(".deltaMinBps");
        uint256[] memory expBand = json.readUintArray(".bandBps");
        uint256[] memory expPrem = json.readUintArray(".premiumBps");

        assertEq(n, 20);
        for (uint256 i = 0; i < n; ++i) {
            uint256 sigma = sigmaX100[i] * 1e16;
            assertApproxEqAbs(JitterMath.windowLower(deltaBps[i], feeBps[i], sigma), expLower[i], 1, "lower");
            assertApproxEqAbs(JitterMath.windowUpper(deltaBps[i], feeBps[i], sigma, K[i]), expUpper[i], 1, "upper");
            assertApproxEqAbs(JitterMath.window(deltaBps[i], feeBps[i], sigma, K[i]), expWindow[i], 1, "window");
            assertApproxEqAbs(JitterMath.deltaMinBps(feeBps[i], sigma, K[i], W[i]), expDmin[i], 1, "dmin");
            assertApproxEqAbs(JitterMath.bandBps(sigma, K[i], W[i]), expBand[i], 1, "band");
            assertApproxEqAbs(JitterMath.premiumBps(sigma, K[i], W[i]), expPrem[i], 1, "premium");
        }
    }

    function testFuzz_windowInBoundsOrZero(uint256 deltaBps, uint256 feeBps, uint256 sigmaBps, uint256 K) public pure {
        deltaBps = bound(deltaBps, 0, 10_000);
        feeBps = bound(feeBps, 0, 100);
        sigmaBps = bound(sigmaBps, 1e18, 50e18);
        K = bound(K, JitterMath.K_MIN, 16);

        uint256 w = JitterMath.window(deltaBps, feeBps, sigmaBps, K);
        if (w == 0) {
            uint256 hi = JitterMath.windowUpper(deltaBps, feeBps, sigmaBps, K);
            uint256 lo = JitterMath.windowLower(deltaBps, feeBps, sigmaBps);
            assertTrue(hi < JitterMath.W_MIN || hi < lo || (hi > JitterMath.W_MAX && JitterMath.W_MAX < lo));
        } else {
            assertGe(w, JitterMath.W_MIN);
            assertLe(w, JitterMath.W_MAX);
        }
        if (deltaBps <= feeBps * 2) assertEq(w, 0);
    }

    function testFuzz_sharesSumToPremium(uint256 amount) public pure {
        amount = bound(amount, 0, type(uint128).max);
        assertEq(JitterMath.lpShare(amount) + JitterMath.settlerShare(amount), amount);
        assertLe(JitterMath.lpShare(amount), amount);
    }

    function testFuzz_deltaMinAtLeastTwoFees(uint256 feeBps, uint256 sigmaBps, uint256 K, uint256 W) public pure {
        feeBps = bound(feeBps, 0, 100);
        sigmaBps = bound(sigmaBps, 1e18, 50e18);
        K = bound(K, JitterMath.K_MIN, 16);
        W = bound(W, JitterMath.W_MIN, JitterMath.W_MAX);
        uint256 dmin = JitterMath.deltaMinBps(feeBps, sigmaBps, K, W);
        assertGe(dmin, 2 * feeBps);
    }
}
