// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test, Vm} from "forge-std/Test.sol";
import {Deployers} from "@uniswap/v4-core/test/utils/Deployers.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {IHooks} from "v4-core/interfaces/IHooks.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "v4-core/types/PoolId.sol";
import {Currency, CurrencyLibrary} from "v4-core/types/Currency.sol";
import {BalanceDelta} from "v4-core/types/BalanceDelta.sol";
import {Hooks} from "v4-core/libraries/Hooks.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";
import {SwapParams, ModifyLiquidityParams} from "v4-core/types/PoolOperation.sol";
import {PoolSwapTest} from "v4-core/test/PoolSwapTest.sol";
import {HookMiner} from "v4-periphery/utils/HookMiner.sol";

import {JitterHook} from "../src/JitterHook.sol";
import {JitterMath} from "../src/params/JitterMath.sol";
import {BlockhashEntropy} from "../src/entropy/BlockhashEntropy.sol";

/// @notice D1 exit gate: commit + cancel returns exact input to the beneficiary.
///         T10 (beneficiary required) and T8 (no early cancel).
contract JitterAccountingTest is Test, Deployers {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;
    using CurrencyLibrary for Currency;

    JitterHook hook;
    BlockhashEntropy entropy;
    PoolKey hookedKey;
    PoolId hookedId;

    address beneficiary = makeAddr("beneficiary");

    int24 constant TICK_LO = -60_000;
    int24 constant TICK_HI = 60_000;
    int256 constant LIQ = 1e22;
    uint256 constant SMALL = 1e15;
    uint256 constant LARGE = 80 ether;

    function setUp() public {
        deployFreshManagerAndRouters();
        deployMintAndApprove2Currencies();
        _deployHook();
        (hookedKey, hookedId) = initPool(currency0, currency1, IHooks(address(hook)), 500, SQRT_PRICE_1_1);
        modifyLiquidityRouter.modifyLiquidity(
            hookedKey,
            ModifyLiquidityParams({tickLower: TICK_LO, tickUpper: TICK_HI, liquidityDelta: LIQ, salt: bytes32(0)}),
            ZERO_BYTES
        );
    }

    function _warm() internal {
        uint256 b = block.number;
        for (uint256 i = 0; i < 36; ++i) {
            b += 1;
            vm.roll(b);
            hook.syncObservation(hookedKey);
        }
    }

    function test_D6_pushPriceOutOfBandRevertsSettle() public {
        _warm();
        bytes32 id = _commit(true, LARGE, beneficiary);
        // Exact-output is never absorbed; it is the griefing swap.
        _swap(true, int256(20 ether), ZERO_BYTES);
        _rollToSlot(id);
        vm.expectRevert(JitterHook.BandBreached.selector);
        hook.settle(id);
    }

    function test_C5_donateIncreasesFeeGrowthAndPaysBounty() public {
        _warm();
        address settler = makeAddr("settler");
        bytes32 id = _commit(true, LARGE, beneficiary);

        (uint256 g0Before, uint256 g1Before) = manager.getFeeGrowthGlobals(hookedId);
        uint256 settlerBefore = currency0.balanceOf(settler);

        _rollToSlot(id);
        vm.prank(settler);
        hook.settle(id);

        (uint256 g0After, uint256 g1After) = manager.getFeeGrowthGlobals(hookedId);
        assertTrue(g0After > g0Before || g1After > g1Before, "C5 donate reached in-range LPs");
        assertGe(currency0.balanceOf(settler), settlerBefore, "settler received bounty (or zero if p=0)");
        assertGt(currency1.balanceOf(beneficiary), 0);
    }

    function test_trendingRegimeDoesNotFire() public {
        uint256 b = block.number;
        int24 tick = 0;
        for (uint256 i = 0; i < 40; ++i) {
            b += 1;
            vm.roll(b);
            tick += 20;
            // Walk the pool so afterSwap records a one-way move.
            swapRouter.swap(
                hookedKey,
                SwapParams({zeroForOne: false, amountSpecified: -int256(2 ether), sqrtPriceLimitX96: MAX_PRICE_LIMIT}),
                PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false}),
                ZERO_BYTES
            );
        }
        (, , uint256 eff,) = hook.observation(hookedId);
        if (eff >= hook.EPS_MAX_WAD()) {
            uint256 nonceBefore = hook.commitNonce();
            _swap(true, -int256(LARGE), abi.encode(beneficiary));
            assertEq(hook.commitNonce(), nonceBefore, "trend must not absorb");
        }
    }

    function test_smallSwap_passthroughWithoutBeneficiary() public {
        uint256 impact =
            JitterMath.priceImpactBps(_sqrtP(), manager.getLiquidity(hookedId), SMALL, true);
        assertLt(impact, hook.DELTA_MIN_BPS());

        uint256 before0 = currency0.balanceOfSelf();
        uint256 before1 = currency1.balanceOfSelf();
        BalanceDelta d = _swap(true, -int256(SMALL), ZERO_BYTES);
        assertLt(d.amount0(), 0);
        assertGt(d.amount1(), 0);
        assertEq(currency0.balanceOfSelf(), before0 - SMALL);
        assertGt(currency1.balanceOfSelf(), before1);
        assertEq(hook.commitNonce(), 0);
    }

    function test_T10_largeSwap_missingBeneficiaryReverts() public {
        _warm();
        vm.expectRevert();
        _swap(true, -int256(LARGE), ZERO_BYTES);

        vm.expectRevert();
        _swap(true, -int256(LARGE), abi.encode(address(0)));

        assertEq(hook.commitNonce(), 0, "no commit stored");
    }

    function test_commitAndCancel_returnsExactInputToBeneficiary() public {
        _warm();
        uint256 payer0 = currency0.balanceOfSelf();
        bytes32 id = _commit(true, LARGE, beneficiary);

        assertEq(currency0.balanceOfSelf(), payer0 - LARGE, "payer spent input");
        assertEq(manager.balanceOf(address(hook), currency0.toId()), LARGE, "hook holds 6909");
        assertEq(currency0.balanceOf(beneficiary), 0);

        uint256 targetBlock = hook.targetBlock(id);
        uint256 window = hook.commitWindow(id);
        uint256 grace = hook.GRACE();
        assertEq(uint8(hook.statusOf(id)), uint8(JitterHook.Status.Pending));
        assertEq(targetBlock, block.number + hook.K());

        vm.prank(beneficiary);
        vm.expectRevert(JitterHook.CancelTooEarly.selector);
        hook.cancel(id);

        vm.roll(uint256(targetBlock) + uint256(window) + uint256(grace) - 1);
        vm.prank(beneficiary);
        vm.expectRevert(JitterHook.CancelTooEarly.selector);
        hook.cancel(id);

        vm.roll(uint256(targetBlock) + uint256(window) + uint256(grace));
        vm.prank(beneficiary);
        hook.cancel(id);

        assertEq(currency0.balanceOf(beneficiary), LARGE, "T8/I5 exact input back");
        assertEq(manager.balanceOf(address(hook), currency0.toId()), 0, "6909 burned");
        assertEq(currency0.balanceOf(address(hook)), 0);
        assertEq(uint8(hook.statusOf(id)), uint8(JitterHook.Status.Cancelled));
    }

    function test_T8_nonBeneficiaryCannotCancel() public {
        _warm();
        bytes32 id = _commit(true, LARGE, beneficiary);
        vm.roll(hook.targetBlock(id) + hook.commitWindow(id) + hook.GRACE());
        vm.expectRevert(JitterHook.NotBeneficiary.selector);
        hook.cancel(id);
    }

    function test_cancelTwiceReverts() public {
        _warm();
        bytes32 id = _commit(true, LARGE, beneficiary);
        vm.roll(hook.targetBlock(id) + hook.commitWindow(id) + hook.GRACE());
        vm.prank(beneficiary);
        hook.cancel(id);
        vm.prank(beneficiary);
        vm.expectRevert(JitterHook.NotPending.selector);
        hook.cancel(id);
    }

    function test_D2_settleAtTarget_tooEarlyAndTooLateRevert() public {
        _warm();
        bytes32 id = _commit(true, LARGE, beneficiary);
        uint256 target = hook.targetBlock(id);

        vm.expectRevert(JitterHook.EntropyNotReady.selector);
        hook.executionSlot(id);

        vm.expectRevert(JitterHook.EntropyNotReady.selector);
        hook.settle(id);

        vm.roll(target);
        vm.expectRevert(JitterHook.EntropyNotReady.selector);
        hook.executionSlot(id);

        vm.roll(target + 1);
        uint256 slot = hook.executionSlot(id);
        assertGe(slot, target + 1);
        assertLt(slot, target + 1 + hook.commitWindow(id));

        if (block.number != slot) {
            vm.expectRevert(JitterHook.WrongSlot.selector);
            hook.settle(id);
            vm.roll(slot);
        }
        hook.settle(id);

        assertEq(uint8(hook.statusOf(id)), uint8(JitterHook.Status.Settled));
        assertGt(currency1.balanceOf(beneficiary), 0, "beneficiary received output");
        assertEq(manager.balanceOf(address(hook), currency0.toId()), 0, "6909 burned");
        assertEq(currency0.balanceOf(address(hook)), 0);
        assertEq(currency1.balanceOf(address(hook)), 0);
    }

    function test_D2_settleMatchesBarePool() public {
        _warm();
        PoolKey memory bareKey;
        (bareKey,) = initPool(currency0, currency1, IHooks(address(0)), 500, SQRT_PRICE_1_1);
        modifyLiquidityRouter.modifyLiquidity(
            bareKey,
            ModifyLiquidityParams({tickLower: TICK_LO, tickUpper: TICK_HI, liquidityDelta: LIQ, salt: bytes32(0)}),
            ZERO_BYTES
        );

        bytes32 id = _commit(true, LARGE, beneficiary);
        _rollToSlot(id);
        hook.settle(id);
        uint256 jitterOut = currency1.balanceOf(beneficiary);

        uint256 before1 = currency1.balanceOfSelf();
        swapRouter.swap(
            bareKey,
            SwapParams({zeroForOne: true, amountSpecified: -int256(LARGE), sqrtPriceLimitX96: MIN_PRICE_LIMIT}),
            PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false}),
            ZERO_BYTES
        );
        uint256 bareOut = currency1.balanceOfSelf() - before1;
        assertGt(jitterOut, 0, "beneficiary received output");
        assertLe(jitterOut, bareOut, "premium is carved from the swap");
    }

    function test_D2_cannotCancelAfterSettle() public {
        _warm();
        bytes32 id = _commit(true, LARGE, beneficiary);
        _rollToSlot(id);
        hook.settle(id);
        vm.roll(block.number + hook.W() + hook.GRACE());
        vm.prank(beneficiary);
        vm.expectRevert(JitterHook.NotPending.selector);
        hook.cancel(id);
    }

    function test_commit_oneForZero() public {
        _warm();
        uint256 payer1 = currency1.balanceOfSelf();
        bytes32 id = _commit(false, LARGE, beneficiary);
        assertEq(currency1.balanceOfSelf(), payer1 - LARGE);
        assertEq(manager.balanceOf(address(hook), currency1.toId()), LARGE);

        vm.roll(hook.targetBlock(id) + hook.commitWindow(id) + hook.GRACE());
        vm.prank(beneficiary);
        hook.cancel(id);
        assertEq(currency1.balanceOf(beneficiary), LARGE);
    }

    function _deployHook() internal {
        entropy = new BlockhashEntropy();
        bytes memory ctor = abi.encode(manager, entropy);
        uint160 flagBits = uint160(
            Hooks.AFTER_INITIALIZE_FLAG | Hooks.BEFORE_SWAP_FLAG | Hooks.AFTER_SWAP_FLAG
                | Hooks.BEFORE_SWAP_RETURNS_DELTA_FLAG
        );
        (address predicted, bytes32 salt) = HookMiner.find(address(this), flagBits, type(JitterHook).creationCode, ctor);
        hook = new JitterHook{salt: salt}(manager, entropy);
        require(address(hook) == predicted, "hook address mismatch");
    }

    function _rollToSlot(bytes32 id) internal {
        uint256 target = hook.targetBlock(id);
        vm.roll(target + 1);
        vm.roll(hook.executionSlot(id));
    }

    function _swap(bool zeroForOne, int256 amountSpecified, bytes memory hookData) internal returns (BalanceDelta) {
        return swapRouter.swap(
            hookedKey,
            SwapParams({
                zeroForOne: zeroForOne,
                amountSpecified: amountSpecified,
                sqrtPriceLimitX96: zeroForOne ? MIN_PRICE_LIMIT : MAX_PRICE_LIMIT
            }),
            PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false}),
            hookData
        );
    }

    function _commit(bool zeroForOne, uint256 amountIn, address to) internal returns (bytes32 id) {
        vm.recordLogs();
        _swap(zeroForOne, -int256(amountIn), abi.encode(to));
        VmLogId memory parsed = _lastCommitted();
        return parsed.id;
    }

    struct VmLogId {
        bytes32 id;
    }

    function _lastCommitted() internal view returns (VmLogId memory parsed) {
        Vm.Log[] memory logs = vm.getRecordedLogs();
        bytes32 topic = JitterHook.Committed.selector;
        for (uint256 i = logs.length; i > 0; --i) {
            if (logs[i - 1].topics[0] == topic) {
                parsed.id = logs[i - 1].topics[1];
                return parsed;
            }
        }
        revert("Committed not found");
    }

    function _sqrtP() internal view returns (uint160 sqrtP) {
        (sqrtP,,,) = manager.getSlot0(hookedId);
    }
}
