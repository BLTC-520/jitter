// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test, console} from "forge-std/Test.sol";
import {Deployers} from "@uniswap/v4-core/test/utils/Deployers.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {IHooks} from "v4-core/interfaces/IHooks.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "v4-core/types/PoolId.sol";
import {Currency, CurrencyLibrary} from "v4-core/types/Currency.sol";
import {BalanceDelta} from "v4-core/types/BalanceDelta.sol";
import {Hooks} from "v4-core/libraries/Hooks.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";
import {SwapParams, ModifyLiquidityParams} from "v4-core/types/PoolOperation.sol";
import {PoolSwapTest} from "v4-core/test/PoolSwapTest.sol";
import {HookMiner} from "v4-periphery/utils/HookMiner.sol";

import {JitterHookSameTx as JitterHook} from "../../src/spike/JitterHookSameTx.sol";
import {JitterMath} from "../../src/params/JitterMath.sol";

/// @notice Frozen D0 exit gate: a large swap round-trips through the hook
///         with correct balances, no CurrencyNotSettled, gas recorded.
contract JitterAccountingD0Test is Test, Deployers {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;
    using CurrencyLibrary for Currency;

    JitterHook hook;
    PoolKey hookedKey;
    PoolKey bareKey;
    PoolId hookedId;

    // Wide, deep book so 1e15 is pass-through and 5e18 is protected.
    int24 constant TICK_LO = -60_000;
    int24 constant TICK_HI = 60_000;
    int256 constant LIQ = 1e22;

    uint256 constant SMALL = 1e15;
    uint256 constant LARGE = 80 ether;

    function setUp() public {
        deployFreshManagerAndRouters();
        deployMintAndApprove2Currencies();
        _deployHook();

        (hookedKey, hookedId) = initPool(currency0, currency1, IHooks(address(hook)), 3000, SQRT_PRICE_1_1);
        (bareKey,) = initPool(currency0, currency1, IHooks(address(0)), 3000, SQRT_PRICE_1_1);

        _seed(hookedKey);
        _seed(bareKey);
    }

    function test_hookAddressHasPermissionBits() public view {
        uint160 bits = uint160(address(hook)) & Hooks.ALL_HOOK_MASK;
        assertEq(bits, hook.flags(), "mined address must match getHookPermissions");
    }

    function test_smallSwap_passthroughBothDirections() public {
        _assertPassthrough(true, SMALL);
        _assertPassthrough(false, SMALL);
    }

    function test_exactOutput_alwaysPassthrough() public {
        uint256 in0Before = currency0.balanceOfSelf();
        uint256 in1Before = currency1.balanceOfSelf();

        BalanceDelta hooked = _swap(hookedKey, true, int256(SMALL)); // exact out of token1
        BalanceDelta bare = _swap(bareKey, true, int256(SMALL));

        assertEq(int256(hooked.amount1()), int256(SMALL), "exact-out amount1");
        assertEq(int256(hooked.amount0()), int256(bare.amount0()), "exact-out input matches bare pool");
        assertLt(currency0.balanceOfSelf(), in0Before);
        assertGt(currency1.balanceOfSelf(), in1Before);
    }

    function test_largeSwap_roundTripsSameTx_zeroForOne() public {
        _assertAbsorbedMatchesBare(true, LARGE);
    }

    function test_largeSwap_roundTripsSameTx_oneForZero() public {
        _assertAbsorbedMatchesBare(false, LARGE);
    }

    function test_largeSwap_emitsAbsorbedAndSettled() public {
        uint256 expectedImpact =
            JitterMath.priceImpactBps(_sqrtP(hookedId), manager.getLiquidity(hookedId), LARGE, true);
        assertGe(expectedImpact, hook.DELTA_MIN_BPS(), "fixture must clear the size gate");

        vm.expectEmit(true, true, false, false, address(hook));
        emit JitterHook.AbsorbedAndSettled(hookedId, address(swapRouter), LARGE, 0);
        _swap(hookedKey, true, -int256(LARGE));
    }

    function test_d0_gas_commitSettleAndPassthrough() public {
        uint256 gasBare = _gasSwap(bareKey, true, -int256(SMALL));
        uint256 gasPass = _gasSwap(hookedKey, true, -int256(SMALL));
        uint256 gasAbsorb = _gasSwap(hookedKey, true, -int256(LARGE));

        console.log("D0 gas bare passthrough (small)", gasBare);
        console.log("D0 gas hooked passthrough (small)", gasPass);
        console.log("D0 gas hooked absorb+settle (large)", gasAbsorb);
        console.log("D0 passthrough overhead", gasPass > gasBare ? gasPass - gasBare : 0);

        // Recorded, not gated to a hard ceiling — D8 re-measures.
        assertGt(gasAbsorb, 0);
        assertGt(gasPass, 0);
    }

    function test_hookHoldsNoTokensAfterAbsorb() public {
        _swap(hookedKey, true, -int256(LARGE));
        assertEq(currency0.balanceOf(address(hook)), 0, "hook erc20.0");
        assertEq(currency1.balanceOf(address(hook)), 0, "hook erc20.1");
        assertEq(manager.balanceOf(address(hook), currency0.toId()), 0, "hook 6909.0");
        assertEq(manager.balanceOf(address(hook), currency1.toId()), 0, "hook 6909.1");
    }

    // ── helpers ──────────────────────────────────────────────────────────

    function _deployHook() internal {
        bytes memory ctor = abi.encode(manager);
        (address predicted, bytes32 salt) =
            HookMiner.find(address(this), uint160(Hooks.AFTER_INITIALIZE_FLAG | Hooks.BEFORE_SWAP_FLAG | Hooks.AFTER_SWAP_FLAG | Hooks.BEFORE_SWAP_RETURNS_DELTA_FLAG), type(JitterHook).creationCode, ctor);
        hook = new JitterHook{salt: salt}(manager);
        require(address(hook) == predicted, "hook address mismatch");
    }

    function _seed(PoolKey memory k) internal {
        modifyLiquidityRouter.modifyLiquidity(
            k,
            ModifyLiquidityParams({tickLower: TICK_LO, tickUpper: TICK_HI, liquidityDelta: LIQ, salt: bytes32(0)}),
            ZERO_BYTES
        );
    }

    function _swap(PoolKey memory k, bool zeroForOne, int256 amountSpecified) internal returns (BalanceDelta) {
        return swapRouter.swap(
            k,
            SwapParams({
                zeroForOne: zeroForOne,
                amountSpecified: amountSpecified,
                sqrtPriceLimitX96: zeroForOne ? MIN_PRICE_LIMIT : MAX_PRICE_LIMIT
            }),
            PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false}),
            ZERO_BYTES
        );
    }

    function _assertPassthrough(bool zeroForOne, uint256 amountIn) internal {
        uint256 impact = JitterMath.priceImpactBps(_sqrtP(hookedId), manager.getLiquidity(hookedId), amountIn, zeroForOne);
        assertLt(impact, hook.DELTA_MIN_BPS(), "fixture must miss the size gate");

        BalanceDelta hooked = _swap(hookedKey, zeroForOne, -int256(amountIn));
        BalanceDelta bare = _swap(bareKey, zeroForOne, -int256(amountIn));
        assertEq(int256(hooked.amount0()), int256(bare.amount0()), "passthrough amount0");
        assertEq(int256(hooked.amount1()), int256(bare.amount1()), "passthrough amount1");
    }

    function _assertAbsorbedMatchesBare(bool zeroForOne, uint256 amountIn) internal {
        uint256 impact =
            JitterMath.priceImpactBps(_sqrtP(hookedId), manager.getLiquidity(hookedId), amountIn, zeroForOne);
        assertGe(impact, hook.DELTA_MIN_BPS(), "fixture must clear the size gate");

        uint256 c0Before = currency0.balanceOfSelf();
        uint256 c1Before = currency1.balanceOfSelf();

        vm.expectEmit(true, true, false, false, address(hook));
        emit JitterHook.AbsorbedAndSettled(hookedId, address(swapRouter), amountIn, 0);
        BalanceDelta hooked = _swap(hookedKey, zeroForOne, -int256(amountIn));

        uint256 c0After = currency0.balanceOfSelf();
        uint256 c1After = currency1.balanceOfSelf();

        if (zeroForOne) {
            assertEq(uint256(int256(-hooked.amount0())), amountIn, "spent exact in");
            assertGt(hooked.amount1(), 0, "received token1");
            assertEq(c0Before - c0After, amountIn, "wallet token0");
            assertEq(c1After - c1Before, uint256(int256(hooked.amount1())), "wallet token1");
        } else {
            assertEq(uint256(int256(-hooked.amount1())), amountIn, "spent exact in");
            assertGt(hooked.amount0(), 0, "received token0");
            assertEq(c1Before - c1After, amountIn, "wallet token1");
            assertEq(c0After - c0Before, uint256(int256(hooked.amount0())), "wallet token0");
        }

        // Same size against an identical unhooked book must match. The D0 path
        // is the native curve, just routed through hook deltas.
        BalanceDelta bare = _swap(bareKey, zeroForOne, -int256(amountIn));
        assertEq(int256(hooked.amount0()), int256(bare.amount0()), "absorb amount0 == bare");
        assertEq(int256(hooked.amount1()), int256(bare.amount1()), "absorb amount1 == bare");
    }

    function _sqrtP(PoolId id) internal view returns (uint160 sqrtP) {
        (sqrtP,,,) = manager.getSlot0(id);
    }

    function _gasSwap(PoolKey memory k, bool zeroForOne, int256 amountSpecified) internal returns (uint256) {
        uint256 before = gasleft();
        _swap(k, zeroForOne, amountSpecified);
        return before - gasleft();
    }
}
