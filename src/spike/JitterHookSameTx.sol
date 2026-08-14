// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {BaseHook} from "uniswap-hooks/base/BaseHook.sol";
import {Hooks} from "v4-core/libraries/Hooks.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "v4-core/types/PoolId.sol";
import {BalanceDelta} from "v4-core/types/BalanceDelta.sol";
import {BeforeSwapDelta, BeforeSwapDeltaLibrary, toBeforeSwapDelta} from "v4-core/types/BeforeSwapDelta.sol";
import {SwapParams} from "v4-core/types/PoolOperation.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";
import {SafeCast} from "v4-core/libraries/SafeCast.sol";

import {JitterMath} from "../params/JitterMath.sol";

/// @notice Frozen D0 spike: size-gated absorb via `beforeSwapReturnDelta`,
///         settled in the same unlock with zero delay.
contract JitterHookSameTx is BaseHook {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;
    using SafeCast for uint256;

    /// @dev Recommended operating point from PRD §5.5. D5 replaces this with
    ///      the closed-form `δ_min(σ_b)`.
    uint256 public constant DELTA_MIN_BPS = 50;

    event AbsorbedAndSettled(PoolId indexed poolId, address indexed sender, uint256 amountIn, int128 amountOut);

    constructor(IPoolManager _poolManager) BaseHook(_poolManager) {}

    /// @notice Permission bits that must be mined into the deployed address.
    function flags() public pure returns (uint160) {
        return uint160(
            Hooks.AFTER_INITIALIZE_FLAG | Hooks.BEFORE_SWAP_FLAG | Hooks.AFTER_SWAP_FLAG
                | Hooks.BEFORE_SWAP_RETURNS_DELTA_FLAG
        );
    }

    function getHookPermissions() public pure override returns (Hooks.Permissions memory) {
        return Hooks.Permissions({
            beforeInitialize: false,
            afterInitialize: true,
            beforeAddLiquidity: false,
            afterAddLiquidity: false,
            beforeRemoveLiquidity: false,
            afterRemoveLiquidity: false,
            beforeSwap: true,
            afterSwap: true,
            beforeDonate: false,
            afterDonate: false,
            beforeSwapReturnDelta: true,
            afterSwapReturnDelta: false,
            afterAddLiquidityReturnDelta: false,
            afterRemoveLiquidityReturnDelta: false
        });
    }

    function _afterInitialize(address, PoolKey calldata, uint160, int24) internal pure override returns (bytes4) {
        return this.afterInitialize.selector;
    }

    function _beforeSwap(address sender, PoolKey calldata key, SwapParams calldata params, bytes calldata hookData)
        internal
        override
        returns (bytes4, BeforeSwapDelta, uint24)
    {
        // Nested settlement swap: PoolManager already skips callbacks when the
        // hook is the caller. Keep the explicit bypass so a future path that
        // re-enters with a different msg.sender cannot commit itself.
        if (sender == address(this)) {
            return (this.beforeSwap.selector, BeforeSwapDeltaLibrary.ZERO_DELTA, 0);
        }

        if (!_shouldAbsorb(key, params)) {
            return (this.beforeSwap.selector, BeforeSwapDeltaLibrary.ZERO_DELTA, 0);
        }

        // Same-tx settle: run the real curve as the hook (callbacks suppressed),
        // then return deltas that make the original swapper pay input and
        // receive output. Hook nets to zero. See D0 notes in JitterAccounting.
        BalanceDelta inner = poolManager.swap(key, params, hookData);

        uint256 amountIn = uint256(-params.amountSpecified);
        int128 unspecifiedOut = params.zeroForOne ? inner.amount1() : inner.amount0();

        emit AbsorbedAndSettled(key.toId(), sender, amountIn, unspecifiedOut);

        return (this.beforeSwap.selector, toBeforeSwapDelta(amountIn.toInt128(), -unspecifiedOut), 0);
    }

    function _afterSwap(address, PoolKey calldata, SwapParams calldata, BalanceDelta, bytes calldata)
        internal
        pure
        override
        returns (bytes4, int128)
    {
        return (this.afterSwap.selector, 0);
    }

    function _shouldAbsorb(PoolKey calldata key, SwapParams calldata params) internal view returns (bool) {
        // Exact-output has no stable notional. D1+ also require beneficiary.
        if (params.amountSpecified >= 0) return false;

        uint256 amountIn = uint256(-params.amountSpecified);
        PoolId id = key.toId();
        (uint160 sqrtPriceX96,,,) = poolManager.getSlot0(id);
        uint128 liquidity = poolManager.getLiquidity(id);
        return JitterMath.priceImpactBps(sqrtPriceX96, liquidity, amountIn, params.zeroForOne) >= DELTA_MIN_BPS;
    }
}
