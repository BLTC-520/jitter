// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test, Vm, console} from "forge-std/Test.sol";
import {Deployers} from "@uniswap/v4-core/test/utils/Deployers.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {IHooks} from "v4-core/interfaces/IHooks.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "v4-core/types/PoolId.sol";
import {Currency, CurrencyLibrary} from "v4-core/types/Currency.sol";
import {Hooks} from "v4-core/libraries/Hooks.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";
import {SwapParams, ModifyLiquidityParams} from "v4-core/types/PoolOperation.sol";
import {PoolSwapTest} from "v4-core/test/PoolSwapTest.sol";
import {HookMiner} from "v4-periphery/utils/HookMiner.sol";
import {IERC20Minimal} from "v4-core/interfaces/external/IERC20Minimal.sol";

import {SandwichBot} from "../src/SandwichBot.sol";
import {AsyncSwapHook} from "../src/AsyncSwapHook.sol";
import {JitterHook} from "../src/JitterHook.sol";
import {BlockhashEntropy} from "../src/entropy/BlockhashEntropy.sol";

/// @notice D8: three pools, one attacker, one victim size. The only variable is
///         the hook. Attacker P&L in the quote token must cross zero once —
///         between the AsyncSwap pool and the Jitter pool.
contract SandwichComparisonTest is Test, Deployers {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;
    using CurrencyLibrary for Currency;

    uint24 constant FEE = 500;
    int24 constant TICK_LO = -60_000;
    int24 constant TICK_HI = 60_000;
    int256 constant LIQ = 1e22;

    uint256 constant VICTIM_SIZE = 80 ether;
    uint256 constant FRONT_SIZE = 5 ether;
    uint256 constant EXHAUST_FRONT = 1 ether;
    uint256 constant BAND_PUSH = 20 ether;

    PoolKey baselineKey;
    PoolKey asyncKey;
    PoolKey jitterKey;

    AsyncSwapHook asyncHook;
    JitterHook jitterHook;
    BlockhashEntropy entropy;
    SandwichBot bot;

    address victim = makeAddr("victim");

    function setUp() public {
        deployFreshManagerAndRouters();
        deployMintAndApprove2Currencies();

        asyncHook = _deployAsync();
        (jitterHook, entropy) = _deployJitter();

        (baselineKey,) = initPool(currency0, currency1, IHooks(address(0)), FEE, SQRT_PRICE_1_1);
        (asyncKey,) = initPool(currency0, currency1, IHooks(address(asyncHook)), FEE, SQRT_PRICE_1_1);
        (jitterKey,) = initPool(currency0, currency1, IHooks(address(jitterHook)), FEE, SQRT_PRICE_1_1);

        _seed(baselineKey);
        _seed(asyncKey);
        _seed(jitterKey);
        _warmJitter();

        bot = new SandwichBot(manager, swapRouter);
        _fundAndApprove(address(bot), 2_000 ether);
        _fundAndApprove(victim, 2_000 ether);
    }

    function test_baseline_sandwichIsProfitable() public {
        int256 pnl = _runBaseline();
        console.log("baseline attacker pnl (token0+token1 wei):");
        console.logInt(pnl);
        assertGt(pnl, 0, "baseline: sandwich should be profitable");
    }

    function test_asyncSwap_sandwichSurvivesTheDelay() public {
        int256 pnl = _runAsync();
        console.log("asyncswap attacker pnl (token0+token1 wei):");
        console.logInt(pnl);
        assertGt(pnl, 0, "asyncswap: atomic sandwich should still profit");
    }

    function test_asyncSwap_delayIsComputableAtCommit() public {
        uint256 t = block.timestamp;
        uint256 rand = block.prevrandao;

        bytes32 swapId = _victimAsync();
        AsyncSwapHook.PendingSwap memory p = asyncHook.getPendingSwap(swapId);

        uint256 seed = uint256(keccak256(abi.encodePacked(t, rand, swapId)));
        uint256 predicted = t + 24 + (seed % 60);
        assertEq(uint256(p.validAfter), predicted, "delay was not predictable");
    }

    function test_jitter_slotIsNotDerivableAtCommit() public {
        bytes32 id = _victimCommit();
        uint256 target = jitterHook.targetBlock(id);
        assertGt(target, block.number, "target must be future");
        vm.expectRevert(JitterHook.EntropyNotReady.selector);
        jitterHook.executionSlot(id);

        vm.roll(target);
        vm.expectRevert(JitterHook.EntropyNotReady.selector);
        jitterHook.executionSlot(id);

        vm.roll(target + 1);
        uint256 slot = jitterHook.executionSlot(id);
        uint256 w = jitterHook.commitWindow(id);
        assertGe(slot, target + 1, "slot after hash exists");
        assertLt(slot, target + 1 + w, "slot inside window");
    }

    function test_jitter_settleIsAtomicallyUntriggerable() public {
        bytes32 id = _victimCommit();
        uint256 target = jitterHook.targetBlock(id);
        vm.roll(target + 1);
        uint256 slot = jitterHook.executionSlot(id);

        if (slot > target + 1) {
            vm.roll(slot - 1);
        } else {
            vm.roll(target);
        }
        vm.prank(address(bot));
        vm.expectRevert();
        jitterHook.settle(id);
    }

    function test_jitter_exhaustionCampaignIsUnprofitable() public {
        int256 pnl = _runJitterExhaustion();
        console.log("jitter campaign attacker pnl over W blocks (token0+token1 wei):");
        console.logInt(pnl);
        assertLt(pnl, 0, "jitter: exhaustion campaign must lose money");
    }

    function test_jitter_bandCapsExtractionOnTheHit() public {
        bytes32 id = _victimCommit();
        _rollToSlot(id);

        int256 before = _mark(address(bot));
        vm.prank(address(bot));
        bot.speculativeFrontRun(jitterKey, true, BAND_PUSH);

        vm.expectRevert(JitterHook.BandBreached.selector);
        jitterHook.settle(id);

        // Do not exact-in the 20 ether inventory back through the hooked pool —
        // that size clears the gate and reverts MissingBeneficiary. The front-run
        // already paid the fee; settle refusing the fill is C3.
        assertLt(_mark(address(bot)) - before, 0, "jitter: band should make the single-shot attack lose money");
    }

    /// @notice Headline D8 table. One attacker, three pools, one victim size.
    function test_D8_pnlCrossesZeroOnce() public {
        int256 baseline = _runBaseline();
        int256 asyncPnl = _runAsync();
        int256 jitter = _runJitterExhaustion();

        console.log("=== D8 attacker P&L (token0+token1 wei, 1:1 start) ===");
        console.log("baseline");
        console.logInt(baseline);
        console.log("asyncswap");
        console.logInt(asyncPnl);
        console.log("jitter");
        console.logInt(jitter);

        assertGt(baseline, 0, "baseline profitable");
        assertGt(asyncPnl, 0, "async still profitable");
        assertLt(jitter, 0, "jitter campaign loses");
        assertGt(asyncPnl, jitter, "crosses zero between async and jitter");
    }

    function _mark(address who) internal view returns (int256) {
        return int256(currency0.balanceOf(who) + currency1.balanceOf(who));
    }

    function _runBaseline() internal returns (int256 pnl) {
        int256 before = _mark(address(bot));
        vm.prank(address(bot));
        bot.speculativeFrontRun(baselineKey, true, FRONT_SIZE);
        _victimSwap(baselineKey, ZERO_BYTES);
        vm.prank(address(bot));
        bot.backRun(baselineKey, true);
        pnl = _mark(address(bot)) - before;
    }

    function _runAsync() internal returns (int256 pnl) {
        bytes32 swapId = _victimAsync();
        AsyncSwapHook.PendingSwap memory p = asyncHook.getPendingSwap(swapId);
        vm.warp(p.validAfter);
        int256 before = _mark(address(bot));
        vm.prank(address(bot));
        bot.sandwichAtomic(asyncKey, true, FRONT_SIZE, address(asyncHook), swapId);
        pnl = _mark(address(bot)) - before;
    }

    function _runJitterExhaustion() internal returns (int256 pnl) {
        bytes32 id = _victimCommit();
        uint256 target = jitterHook.targetBlock(id);
        uint256 w = jitterHook.commitWindow(id);
        vm.roll(target + 1);
        uint256 slot = jitterHook.executionSlot(id);

        int256 before = _mark(address(bot));
        for (uint256 b = target + 1; b <= target + w; ++b) {
            vm.roll(b);
            vm.prank(address(bot));
            bot.speculativeFrontRun(jitterKey, true, EXHAUST_FRONT);
            if (b == slot) {
                jitterHook.settle(id);
                vm.prank(address(bot));
                bot.backRun(jitterKey, true);
            } else {
                vm.prank(address(bot));
                bot.unwind(jitterKey, true);
            }
        }
        pnl = _mark(address(bot)) - before;
    }

    function _victimSwap(PoolKey memory key, bytes memory hookData) internal {
        vm.prank(victim);
        swapRouter.swap(
            key,
            SwapParams({
                zeroForOne: true, amountSpecified: -int256(VICTIM_SIZE), sqrtPriceLimitX96: TickMath.MIN_SQRT_PRICE + 1
            }),
            PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false}),
            hookData
        );
    }

    function _victimAsync() internal returns (bytes32 id) {
        vm.recordLogs();
        _victimSwap(asyncKey, ZERO_BYTES);
        bytes32 topic = AsyncSwapHook.SwapPaused.selector;
        Vm.Log[] memory logs = vm.getRecordedLogs();
        for (uint256 i = logs.length; i > 0; --i) {
            if (logs[i - 1].topics[0] == topic) return logs[i - 1].topics[1];
        }
        revert("SwapPaused not found");
    }

    function _victimCommit() internal returns (bytes32 id) {
        vm.recordLogs();
        _victimSwap(jitterKey, abi.encode(victim));
        bytes32 topic = JitterHook.Committed.selector;
        Vm.Log[] memory logs = vm.getRecordedLogs();
        for (uint256 i = logs.length; i > 0; --i) {
            if (logs[i - 1].topics[0] == topic) return logs[i - 1].topics[1];
        }
        revert("Committed not found");
    }

    function _rollToSlot(bytes32 id) internal {
        uint256 target = jitterHook.targetBlock(id);
        vm.roll(target + 1);
        vm.roll(jitterHook.executionSlot(id));
    }

    function _seed(PoolKey memory key) internal {
        modifyLiquidityRouter.modifyLiquidity(
            key,
            ModifyLiquidityParams({tickLower: TICK_LO, tickUpper: TICK_HI, liquidityDelta: LIQ, salt: bytes32(0)}),
            ZERO_BYTES
        );
    }

    function _warmJitter() internal {
        uint256 b = block.number;
        for (uint256 i; i < 36; ++i) {
            b += 1;
            vm.roll(b);
            jitterHook.syncObservation(jitterKey);
        }
    }

    function _deployAsync() internal returns (AsyncSwapHook hook) {
        uint160 flags = uint160(Hooks.BEFORE_SWAP_FLAG | Hooks.BEFORE_SWAP_RETURNS_DELTA_FLAG);
        bytes memory ctor = abi.encode(manager);
        (address predicted, bytes32 salt) = HookMiner.find(address(this), flags, type(AsyncSwapHook).creationCode, ctor);
        hook = new AsyncSwapHook{salt: salt}(manager);
        require(address(hook) == predicted, "async hook address");
    }

    function _deployJitter() internal returns (JitterHook hook, BlockhashEntropy ent) {
        ent = new BlockhashEntropy();
        uint160 flags = uint160(
            Hooks.AFTER_INITIALIZE_FLAG | Hooks.BEFORE_SWAP_FLAG | Hooks.AFTER_SWAP_FLAG
                | Hooks.BEFORE_SWAP_RETURNS_DELTA_FLAG
        );
        bytes memory ctor = abi.encode(manager, ent);
        (address predicted, bytes32 salt) = HookMiner.find(address(this), flags, type(JitterHook).creationCode, ctor);
        hook = new JitterHook{salt: salt}(manager, ent);
        require(address(hook) == predicted, "jitter hook address");
    }

    function _fundAndApprove(address who, uint256 amount) internal {
        deal(Currency.unwrap(currency0), who, amount);
        deal(Currency.unwrap(currency1), who, amount);
        vm.startPrank(who);
        IERC20Minimal(Currency.unwrap(currency0)).approve(address(swapRouter), type(uint256).max);
        IERC20Minimal(Currency.unwrap(currency1)).approve(address(swapRouter), type(uint256).max);
        vm.stopPrank();
    }
}
