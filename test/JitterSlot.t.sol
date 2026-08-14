// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test, Vm} from "forge-std/Test.sol";
import {Deployers} from "@uniswap/v4-core/test/utils/Deployers.sol";
import {IHooks} from "v4-core/interfaces/IHooks.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {Hooks} from "v4-core/libraries/Hooks.sol";
import {SwapParams, ModifyLiquidityParams} from "v4-core/types/PoolOperation.sol";
import {PoolSwapTest} from "v4-core/test/PoolSwapTest.sol";
import {HookMiner} from "v4-periphery/utils/HookMiner.sol";

import {JitterHook} from "../src/JitterHook.sol";
import {BlockhashEntropy} from "../src/entropy/BlockhashEntropy.sol";

/// @notice C1: the settlement slot is not computable at commit time.
contract JitterSlotTest is Test, Deployers {
    JitterHook hook;
    BlockhashEntropy entropy;
    PoolKey hookedKey;
    address beneficiary = makeAddr("beneficiary");

    function setUp() public {
        deployFreshManagerAndRouters();
        deployMintAndApprove2Currencies();
        entropy = new BlockhashEntropy();
        uint160 flags = uint160(
            Hooks.AFTER_INITIALIZE_FLAG | Hooks.BEFORE_SWAP_FLAG | Hooks.AFTER_SWAP_FLAG
                | Hooks.BEFORE_SWAP_RETURNS_DELTA_FLAG
        );
        (address predicted, bytes32 salt) =
            HookMiner.find(address(this), flags, type(JitterHook).creationCode, abi.encode(manager, entropy));
        hook = new JitterHook{salt: salt}(manager, entropy);
        require(address(hook) == predicted);
        (hookedKey,) = initPool(currency0, currency1, IHooks(address(hook)), 500, SQRT_PRICE_1_1);
        modifyLiquidityRouter.modifyLiquidity(
            hookedKey,
            ModifyLiquidityParams({tickLower: -60_000, tickUpper: 60_000, liquidityDelta: 1e22, salt: 0}),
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

    function test_jitter_slotIsNotDerivableAtCommit() public {
        _warm();
        vm.recordLogs();
        swapRouter.swap(
            hookedKey,
            SwapParams({zeroForOne: true, amountSpecified: -int256(80 ether), sqrtPriceLimitX96: MIN_PRICE_LIMIT}),
            PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false}),
            abi.encode(beneficiary)
        );
        bytes32 id = _committedId();
        uint256 target = hook.targetBlock(id);
        // Entropy does not exist at commit. Returning a sentinel would be a bug.
        vm.expectRevert(JitterHook.EntropyNotReady.selector);
        hook.executionSlot(id);

        // Still unreadable on the target block itself (blockhash of current = 0).
        vm.roll(target);
        vm.expectRevert(JitterHook.EntropyNotReady.selector);
        hook.executionSlot(id);

        vm.roll(target + 1);
        uint256 slot = hook.executionSlot(id);
        assertGe(slot, target + 1, "slot after hash exists");
        assertLt(slot, target + 1 + hook.commitWindow(id), "slot inside window");

        // After the hash exists, the slot is a function of that hash, not of
        // any field written at commit. C1 is the revert at commitBlock above.
        assertTrue(uint256(blockhash(target)) != 0);
    }

    function test_settleOutsideExactSlotReverts() public {
        _warm();
        vm.recordLogs();
        swapRouter.swap(
            hookedKey,
            SwapParams({zeroForOne: true, amountSpecified: -int256(80 ether), sqrtPriceLimitX96: MIN_PRICE_LIMIT}),
            PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false}),
            abi.encode(beneficiary)
        );
        bytes32 id = _committedId();
        uint256 target = hook.targetBlock(id);
        vm.roll(target + 1);
        uint256 slot = hook.executionSlot(id);

        if (slot != target + 1) {
            vm.expectRevert(JitterHook.WrongSlot.selector);
            hook.settle(id);
        }
        vm.roll(slot + 1);
        vm.expectRevert(JitterHook.WrongSlot.selector);
        hook.settle(id);
    }

    function test_T11_cancelWhenBlockhashExpired() public {
        _warm();
        vm.recordLogs();
        swapRouter.swap(
            hookedKey,
            SwapParams({zeroForOne: true, amountSpecified: -int256(80 ether), sqrtPriceLimitX96: MIN_PRICE_LIMIT}),
            PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false}),
            abi.encode(beneficiary)
        );
        bytes32 id = _committedId();
        uint256 target = hook.targetBlock(id);
        vm.roll(target + 257);
        vm.expectRevert(JitterHook.EntropyNotReady.selector);
        hook.executionSlot(id);
        vm.prank(beneficiary);
        hook.cancel(id);
    }

    function test_BlockhashEntropy_KTooSmall() public {
        vm.expectRevert(BlockhashEntropy.KTooSmall.selector);
        entropy.request(bytes32(uint256(1)), block.number + 1);
    }

    function _committedId() internal view returns (bytes32 id) {
        Vm.Log[] memory logs = vm.getRecordedLogs();
        bytes32 topic = JitterHook.Committed.selector;
        for (uint256 i = logs.length; i > 0; --i) {
            if (logs[i - 1].topics[0] == topic) return logs[i - 1].topics[1];
        }
        revert("Committed not found");
    }
}
