// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {Currency} from "v4-core/types/Currency.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {SwapParams} from "v4-core/types/PoolOperation.sol";
import {PoolSwapTest} from "v4-core/test/PoolSwapTest.sol";

interface IAsyncSwapHook {
    function executeSwap(bytes32 swapId) external;
}

interface IJitterHook {
    /// @notice Settles a committed swap. MUST revert unless `block.number`
    ///         equals the derived slot, and MUST revert if the fill price
    ///         falls outside the commit-time band.
    function settle(bytes32 commitId) external;

    /// @notice The execution slot. MUST revert before the target block's
    ///         blockhash exists — this is the property under test.
    function executionSlot(bytes32 commitId) external view returns (uint256);

    /// @notice Target block recorded at commit. Public by design; knowing it
    ///         must not reveal the execution slot.
    function targetBlock(bytes32 commitId) external view returns (uint256);
}

/// @notice A sandwich attacker. Two attack surfaces, deliberately separated:
///         - `sandwichAtomic` needs to control WHEN the victim executes.
///         - `speculativeFrontRun` / `unwind` is what an attacker is reduced to
///           when it cannot control that moment.
///         The comparative test measures P&L in the quote currency for both.
contract SandwichBot {
    IPoolManager public immutable poolManager;
    PoolSwapTest public immutable router;

    uint256 public inventory;
    uint256 public gasBudgetSpent;

    constructor(IPoolManager _pm, PoolSwapTest _router) {
        poolManager = _pm;
        router = _router;
    }

    function sandwichAtomic(PoolKey calldata key, bool zeroForOne, uint256 frontRunAmount, address hook, bytes32 swapId)
        external
        returns (int256 profitQuote)
    {
        Currency quote = zeroForOne ? key.currency1 : key.currency0;
        uint256 balBefore = quote.balanceOfSelf();

        // Exact-out so the buy cannot trip a size-gated exact-in absorb.
        uint256 bought = _buyExactOut(key, zeroForOne, frontRunAmount);
        IAsyncSwapHook(hook).executeSwap(swapId);
        _sellExactIn(key, !zeroForOne, bought);

        uint256 balAfter = quote.balanceOfSelf();
        profitQuote = int256(balAfter) - int256(balBefore);
    }

    function speculativeFrontRun(PoolKey calldata key, bool zeroForOne, uint256 amount) external {
        require(inventory == 0, "position already open");
        inventory = _buyExactOut(key, zeroForOne, amount);
    }

    function unwind(PoolKey calldata key, bool zeroForOne) external {
        require(inventory > 0, "nothing to unwind");
        uint256 held = inventory;
        inventory = 0;
        _sellExactIn(key, !zeroForOne, held);
    }

    function backRun(PoolKey calldata key, bool zeroForOne) external returns (uint256 out) {
        require(inventory > 0, "no position");
        uint256 held = inventory;
        inventory = 0;
        out = _sellExactIn(key, !zeroForOne, held);
    }

    /// @dev Buy `amountOut` of the unspecified token. Exact-out never hits Jitter/Async absorb.
    function _buyExactOut(PoolKey calldata key, bool zeroForOne, uint256 amountOut) internal returns (uint256 bought) {
        Currency outCur = zeroForOne ? key.currency1 : key.currency0;
        uint256 before = outCur.balanceOfSelf();
        router.swap(
            key,
            SwapParams({
                zeroForOne: zeroForOne,
                amountSpecified: int256(amountOut),
                sqrtPriceLimitX96: zeroForOne ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1
            }),
            PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false}),
            ""
        );
        bought = outCur.balanceOfSelf() - before;
    }

    function _sellExactIn(PoolKey calldata key, bool zeroForOne, uint256 amountIn) internal returns (uint256 out) {
        Currency outCur = zeroForOne ? key.currency1 : key.currency0;
        uint256 before = outCur.balanceOfSelf();
        router.swap(
            key,
            SwapParams({
                zeroForOne: zeroForOne,
                amountSpecified: -int256(amountIn),
                sqrtPriceLimitX96: zeroForOne ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1
            }),
            PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false}),
            ""
        );
        out = outCur.balanceOfSelf() - before;
    }

    receive() external payable {}
}
