// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {BaseHook} from "uniswap-hooks/base/BaseHook.sol";
import {CurrencySettler} from "uniswap-hooks/utils/CurrencySettler.sol";
import {Hooks} from "v4-core/libraries/Hooks.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "v4-core/interfaces/callback/IUnlockCallback.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "v4-core/types/PoolId.sol";
import {Currency} from "v4-core/types/Currency.sol";
import {BalanceDelta} from "v4-core/types/BalanceDelta.sol";
import {BeforeSwapDelta, BeforeSwapDeltaLibrary, toBeforeSwapDelta} from "v4-core/types/BeforeSwapDelta.sol";
import {SwapParams} from "v4-core/types/PoolOperation.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";
import {SafeCast} from "v4-core/libraries/SafeCast.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";

import {JitterMath} from "./params/JitterMath.sol";

/// @notice Prior-art reproduction for D8 / C4. Not Jitter.
///         Encodes the documented AsyncSwapHook issues:
///         (a) delay is a function of commit-time inputs only
///         (b) `validAfter` is a floor — executeSwap is permissionless after it
///         (c) `sender` (the router) is stored as owner
///         Used only as the comparison pool. Do not deploy as a product.
contract AsyncSwapHook is BaseHook, IUnlockCallback {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;
    using CurrencySettler for Currency;
    using SafeCast for uint256;

    uint256 public constant DELTA_MIN_BPS = 50;
    uint256 public constant EXECUTOR_FEE_BPS = 30;

    struct PendingSwap {
        PoolKey key;
        address owner;
        bool zeroForOne;
        uint128 amountIn;
        uint64 validAfter;
        bool executed;
    }

    mapping(bytes32 id => PendingSwap) internal _pending;
    uint256 public swapNonce;

    error NotPending();
    error TooEarly();

    event SwapPaused(bytes32 indexed swapId, uint256 validAfter);

    constructor(IPoolManager _poolManager) BaseHook(_poolManager) {}

    function flags() public pure returns (uint160) {
        return uint160(Hooks.BEFORE_SWAP_FLAG | Hooks.BEFORE_SWAP_RETURNS_DELTA_FLAG);
    }

    function getHookPermissions() public pure override returns (Hooks.Permissions memory) {
        return Hooks.Permissions({
            beforeInitialize: false,
            afterInitialize: false,
            beforeAddLiquidity: false,
            afterAddLiquidity: false,
            beforeRemoveLiquidity: false,
            afterRemoveLiquidity: false,
            beforeSwap: true,
            afterSwap: false,
            beforeDonate: false,
            afterDonate: false,
            beforeSwapReturnDelta: true,
            afterSwapReturnDelta: false,
            afterAddLiquidityReturnDelta: false,
            afterRemoveLiquidityReturnDelta: false
        });
    }

    function getPendingSwap(bytes32 id) external view returns (PendingSwap memory) {
        return _pending[id];
    }

    function _beforeSwap(address sender, PoolKey calldata key, SwapParams calldata params, bytes calldata)
        internal
        override
        returns (bytes4, BeforeSwapDelta, uint24)
    {
        if (sender == address(this)) {
            return (this.beforeSwap.selector, BeforeSwapDeltaLibrary.ZERO_DELTA, 0);
        }
        if (!_isLargeSwap(key, params)) {
            return (this.beforeSwap.selector, BeforeSwapDeltaLibrary.ZERO_DELTA, 0);
        }

        uint256 amountIn = uint256(-params.amountSpecified);
        Currency specified = params.zeroForOne ? key.currency0 : key.currency1;
        specified.take(poolManager, address(this), amountIn, true);

        bytes32 id = keccak256(abi.encode(key.toId(), sender, amountIn, ++swapNonce));
        uint256 seed = uint256(keccak256(abi.encodePacked(block.timestamp, block.prevrandao, id)));
        uint64 validAfter = uint64(block.timestamp + 24 + (seed % 60));

        _pending[id] = PendingSwap({
            key: key,
            owner: sender,
            zeroForOne: params.zeroForOne,
            amountIn: uint128(amountIn),
            validAfter: validAfter,
            executed: false
        });
        emit SwapPaused(id, validAfter);
        return (this.beforeSwap.selector, toBeforeSwapDelta(amountIn.toInt128(), 0), 0);
    }

    function executeSwap(bytes32 id) external {
        PendingSwap storage p = _pending[id];
        if (p.amountIn == 0 || p.executed) revert NotPending();
        if (block.timestamp < p.validAfter) revert TooEarly();
        p.executed = true;
        poolManager.unlock(abi.encode(id, msg.sender));
    }

    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        if (msg.sender != address(poolManager)) revert NotPoolManager();
        (bytes32 id, address settler) = abi.decode(data, (bytes32, address));
        PendingSwap storage p = _pending[id];

        Currency specified = p.zeroForOne ? p.key.currency0 : p.key.currency1;
        specified.settle(poolManager, address(this), p.amountIn, true);

        BalanceDelta d = poolManager.swap(
            p.key,
            SwapParams({
                zeroForOne: p.zeroForOne,
                amountSpecified: -int256(uint256(p.amountIn)),
                sqrtPriceLimitX96: p.zeroForOne ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1
            }),
            ""
        );

        int128 outSigned = p.zeroForOne ? d.amount1() : d.amount0();
        uint256 amountOut = uint256(int256(outSigned));
        uint256 fee = (amountOut * EXECUTOR_FEE_BPS) / 10_000;
        Currency unspecified = p.zeroForOne ? p.key.currency1 : p.key.currency0;
        if (fee > 0) unspecified.take(poolManager, settler, fee, false);
        unspecified.take(poolManager, p.owner, amountOut - fee, false);
        return "";
    }

    function _isLargeSwap(PoolKey calldata key, SwapParams calldata params) internal view returns (bool) {
        if (params.amountSpecified >= 0) return false;
        uint256 amountIn = uint256(-params.amountSpecified);
        (uint160 sqrtP,,,) = poolManager.getSlot0(key.toId());
        return JitterMath.priceImpactBps(sqrtP, poolManager.getLiquidity(key.toId()), amountIn, params.zeroForOne)
            >= DELTA_MIN_BPS;
    }
}
