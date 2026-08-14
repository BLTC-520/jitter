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
import {IJitterEntropy} from "./entropy/IJitterEntropy.sol";
import {PoolObservation} from "./observation/PoolObservation.sol";

/// @notice Jitter hook. D1: size-gated absorb into ERC-6909 custody + cancel
///         after grace. Settlement is D2.
contract JitterHook is BaseHook, IUnlockCallback {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;
    using CurrencySettler for Currency;
    using SafeCast for uint256;
    using PoolObservation for PoolObservation.State;

    uint256 public constant DELTA_MIN_BPS = 50;
    uint256 public constant K = 2;
    uint256 public constant W = 8;
    uint256 public constant GRACE = 200;
    uint256 public constant EPS_MAX_WAD = 4e17; // 0.40
    uint256 public constant SIGMA_MIN_BPS = 1;

    IJitterEntropy public immutable entropy;

    enum Status {
        Empty,
        Pending,
        Settled,
        Cancelled
    }

    struct Commit {
        PoolKey key;
        address beneficiary;
        Currency specified;
        bool zeroForOne;
        uint128 amountIn;
        uint160 sqrtPriceCommit;
        uint64 targetBlock;
        uint32 window;
        uint32 grace;
        uint32 bandBps;
        uint32 premiumBps;
        Status status;
    }

    enum Action {
        Cancel,
        Settle
    }

    mapping(bytes32 id => Commit) public commits;
    mapping(PoolId id => PoolObservation.State) public obs;
    uint256 public commitNonce;

    error MissingBeneficiary();
    error NotBeneficiary();
    error NotPending();
    error CancelTooEarly();
    error WrongSlot();
    error UnknownAction();
    error EntropyNotReady();
    error BadWindow();
    error BandBreached();

    event Committed(
        bytes32 indexed id,
        PoolId indexed poolId,
        address indexed beneficiary,
        uint256 amountIn,
        uint256 targetBlock
    );
    event Cancelled(bytes32 indexed id, address indexed beneficiary, uint256 amountIn);
    event Settled(bytes32 indexed id, address indexed settler, address indexed beneficiary, uint256 amountOut);

    constructor(IPoolManager _poolManager, IJitterEntropy _entropy) BaseHook(_poolManager) {
        if (K < 2) revert();
        if (W + GRACE >= 256) revert BadWindow();
        entropy = _entropy;
    }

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

    function _afterInitialize(address, PoolKey calldata key, uint160, int24 tick) internal override returns (bytes4) {
        obs[key.toId()].observe(tick);
        return this.afterInitialize.selector;
    }

    function _beforeSwap(address sender, PoolKey calldata key, SwapParams calldata params, bytes calldata hookData)
        internal
        override
        returns (bytes4, BeforeSwapDelta, uint24)
    {
        if (sender == address(this)) {
            return (this.beforeSwap.selector, BeforeSwapDeltaLibrary.ZERO_DELTA, 0);
        }

        if (!_shouldAbsorb(key, params)) {
            return (this.beforeSwap.selector, BeforeSwapDeltaLibrary.ZERO_DELTA, 0);
        }

        address beneficiary = _requireBeneficiary(hookData);
        uint256 amountIn = uint256(-params.amountSpecified);
        Currency specified = params.zeroForOne ? key.currency0 : key.currency1;

        specified.take(poolManager, address(this), amountIn, true);

        (uint160 sqrtPriceCommit,,,) = poolManager.getSlot0(key.toId());
        uint256 target = block.number + K;
        bytes32 id = keccak256(abi.encode(key.toId(), beneficiary, params.zeroForOne, amountIn, block.number, ++commitNonce));

        (uint256 w, uint256 band, uint256 premium) = _params(key, params);
        commits[id] = Commit({
            key: key,
            beneficiary: beneficiary,
            specified: specified,
            zeroForOne: params.zeroForOne,
            amountIn: uint128(amountIn),
            sqrtPriceCommit: sqrtPriceCommit,
            targetBlock: uint64(target),
            window: uint32(w),
            grace: uint32(GRACE),
            bandBps: uint32(band),
            premiumBps: uint32(premium),
            status: Status.Pending
        });

        entropy.request(id, target);
        emit Committed(id, key.toId(), beneficiary, amountIn, target);
        return (this.beforeSwap.selector, toBeforeSwapDelta(amountIn.toInt128(), 0), 0);
    }

    function _afterSwap(address, PoolKey calldata key, SwapParams calldata, BalanceDelta, bytes calldata)
        internal
        override
        returns (bytes4, int128)
    {
        _observe(key);
        return (this.afterSwap.selector, 0);
    }

    /// @notice Beneficiary reclaims the exact input after every possible slot
    ///         has passed (`target + W + grace`). T8 / T10.
    function cancel(bytes32 id) external {
        Commit storage c = commits[id];
        if (c.status != Status.Pending) revert NotPending();
        if (msg.sender != c.beneficiary) revert NotBeneficiary();
        if (!_cancellable(c)) revert CancelTooEarly();

        c.status = Status.Cancelled;
        poolManager.unlock(abi.encode(Action.Cancel, id, msg.sender));
        emit Cancelled(id, c.beneficiary, c.amountIn);
    }

    /// @notice Permissionless settle in the exact slot. A lower bound would
    ///         reintroduce an attacker-chosen window (prior-art issue (b)).
    function settle(bytes32 id) external {
        Commit storage c = commits[id];
        if (c.status != Status.Pending) revert NotPending();
        if (block.number != executionSlot(id)) revert WrongSlot();

        c.status = Status.Settled;
        bytes memory result = poolManager.unlock(abi.encode(Action.Settle, id, msg.sender));
        uint256 amountOut = abi.decode(result, (uint256));
        emit Settled(id, msg.sender, c.beneficiary, amountOut);
    }

    function targetBlock(bytes32 id) external view returns (uint256) {
        return commits[id].targetBlock;
    }

    function statusOf(bytes32 id) external view returns (Status) {
        return commits[id].status;
    }

    function commitWindow(bytes32 id) external view returns (uint256) {
        return commits[id].window;
    }

    /// @notice Advance the observation at the current tick. Tests use this
    ///         to warm the EWMA without moving the book.
    function syncObservation(PoolKey calldata key) external {
        _observe(key);
    }

    function observation(PoolId id)
        external
        view
        returns (bool isWarmed, uint256 sigma, uint256 efficiency, uint256 blocksSeen)
    {
        PoolObservation.State storage o = obs[id];
        return (o.warmed(), o.sigmaBps(), o.efficiencyWad(), o.blocksObserved);
    }

    /// @notice Reverts until entropy exists. Never returns a sentinel zero.
    function executionSlot(bytes32 id) public view returns (uint256) {
        Commit storage c = commits[id];
        if (c.status == Status.Empty) revert NotPending();
        if (!entropy.ready(id)) revert EntropyNotReady();
        // +1: blockhash(target) is zero in block `target` itself. Slot is
        // therefore in [target+1, target+W]. See ADR 0001.
        return uint256(c.targetBlock) + 1 + (entropy.value(id) % uint256(c.window));
    }

    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        if (msg.sender != address(poolManager)) revert NotPoolManager();
        (Action action, bytes32 id, address settler) = abi.decode(data, (Action, bytes32, address));
        Commit storage c = commits[id];

        if (action == Action.Cancel) {
            uint256 amountIn = c.amountIn;
            c.specified.settle(poolManager, address(this), amountIn, true);
            c.specified.take(poolManager, c.beneficiary, amountIn, false);
            return "";
        }

        if (action != Action.Settle) revert UnknownAction();
        return abi.encode(_executeSwap(c, settler));
    }

    function _cancellable(Commit storage c) internal view returns (bool) {
        uint256 target = c.targetBlock;
        // Hash of `target` is unreadable at target+257. Commit can only cancel.
        if (block.number > target + 256) return true;
        return block.number >= target + uint256(c.window) + uint256(c.grace);
    }

    function _executeSwap(Commit storage c, address settler) internal returns (uint256 amountOut) {
        uint256 amountIn = c.amountIn;
        uint256 premium = (amountIn * uint256(c.premiumBps)) / 10_000;
        if (premium >= amountIn) premium = 0;
        uint256 swapIn = amountIn - premium;
        uint256 toLps = JitterMath.lpShare(premium);
        uint256 toSettler = JitterMath.settlerShare(premium);

        c.specified.settle(poolManager, address(this), amountIn, true);

        if (toLps > 0) {
            if (c.zeroForOne) {
                poolManager.donate(c.key, toLps, 0, "");
            } else {
                poolManager.donate(c.key, 0, toLps, "");
            }
        }
        if (toSettler > 0) {
            c.specified.take(poolManager, settler, toSettler, false);
        }

        // Band is on the spot at settle time, not after our own impact.
        // An honest book that nobody touched stays at P0 and always passes.
        _requireInBand(c);

        BalanceDelta d = poolManager.swap(
            c.key,
            SwapParams({
                zeroForOne: c.zeroForOne,
                amountSpecified: -int256(swapIn),
                sqrtPriceLimitX96: c.zeroForOne ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1
            }),
            ""
        );

        _observe(c.key);

        int128 out = c.zeroForOne ? d.amount1() : d.amount0();
        amountOut = uint256(int256(out));
        Currency unspecified = c.zeroForOne ? c.key.currency1 : c.key.currency0;
        unspecified.take(poolManager, c.beneficiary, amountOut, false);
    }

    function _requireInBand(Commit storage c) internal view {
        (uint160 sqrtAfter,,,) = poolManager.getSlot0(c.key.toId());
        int24 tick0 = TickMath.getTickAtSqrtPrice(c.sqrtPriceCommit);
        int24 tick1 = TickMath.getTickAtSqrtPrice(sqrtAfter);
        uint256 moved = uint256(int256(tick0 > tick1 ? tick0 - tick1 : tick1 - tick0));
        if (moved > c.bandBps) revert BandBreached();
    }

    function _observe(PoolKey memory key) internal {
        (, int24 tick,,) = poolManager.getSlot0(key.toId());
        obs[key.toId()].observe(tick);
    }

    function _params(PoolKey calldata key, SwapParams calldata params)
        internal
        view
        returns (uint256 w, uint256 band, uint256 premium)
    {
        PoolObservation.State storage o = obs[key.toId()];
        uint256 sigmaWad = o.sigmaWad();
        uint256 feeBps = JitterMath.feePipsToBps(key.fee);
        uint256 amountIn = uint256(-params.amountSpecified);
        (uint160 sqrtP,,,) = poolManager.getSlot0(key.toId());
        uint256 delta = JitterMath.priceImpactBps(sqrtP, poolManager.getLiquidity(key.toId()), amountIn, params.zeroForOne);
        w = JitterMath.window(delta, feeBps, sigmaWad, K);
        if (w == 0) w = W;
        band = JitterMath.bandBps(sigmaWad, K, w);
        premium = JitterMath.premiumBps(sigmaWad, K, w);
    }

    function _shouldAbsorb(PoolKey calldata key, SwapParams calldata params) internal view returns (bool) {
        if (params.amountSpecified >= 0) return false;

        PoolId id = key.toId();
        PoolObservation.State storage o = obs[id];
        if (!o.warmed()) return false;
        if (o.efficiencyWad() >= EPS_MAX_WAD) return false;

        uint256 amountIn = uint256(-params.amountSpecified);
        (uint160 sqrtP,,,) = poolManager.getSlot0(id);
        uint256 delta = JitterMath.priceImpactBps(sqrtP, poolManager.getLiquidity(id), amountIn, params.zeroForOne);
        uint256 feeBps = JitterMath.feePipsToBps(key.fee);
        uint256 sigmaWad = o.sigmaWad();
        uint256 w = JitterMath.window(delta, feeBps, sigmaWad, K);
        if (w == 0) return false;
        if (delta < JitterMath.deltaMinBps(feeBps, sigmaWad, K, w)) return false;
        if (JitterMath.bandBps(sigmaWad, K, w) > delta) return false;
        return true;
    }

    function _requireBeneficiary(bytes calldata hookData) internal pure returns (address beneficiary) {
        if (hookData.length < 32) revert MissingBeneficiary();
        beneficiary = abi.decode(hookData, (address));
        if (beneficiary == address(0)) revert MissingBeneficiary();
    }
}
