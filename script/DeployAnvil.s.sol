// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {console2} from "forge-std/Script.sol";
import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {PoolManager} from "v4-core/PoolManager.sol";
import {IHooks} from "v4-core/interfaces/IHooks.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "v4-core/types/PoolId.sol";
import {Currency} from "v4-core/types/Currency.sol";
import {SwapParams, ModifyLiquidityParams} from "v4-core/types/PoolOperation.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {PoolSwapTest} from "v4-core/test/PoolSwapTest.sol";
import {PoolModifyLiquidityTest} from "v4-core/test/PoolModifyLiquidityTest.sol";
import {Constants} from "@uniswap/v4-core/test/utils/Constants.sol";
import {SortTokens} from "@uniswap/v4-core/test/utils/SortTokens.sol";

import {JitterDeployBase} from "./JitterDeployBase.sol";
import {JitterHook} from "../src/JitterHook.sol";
import {BlockhashEntropy} from "../src/entropy/BlockhashEntropy.sol";
import {IJitterEntropy} from "../src/entropy/IJitterEntropy.sol";

/// @notice Full local stack: PoolManager, test routers, mock tokens, BlockhashEntropy,
///         mined JitterHook, a seeded 0.05% pool, EWMA warm-up, and a pass-through smoke swap.
///
///         ./script/deploy-anvil.sh
///         forge script script/DeployAnvil.s.sol:DeployAnvil --rpc-url http://127.0.0.1:8545 --broadcast --private-key $ANVIL_PRIVATE_KEY
contract DeployAnvil is JitterDeployBase {
    using PoolIdLibrary for PoolKey;

    uint256 internal constant ANVIL_CHAIN_ID = 31337;
    uint24 internal constant FEE = 500;
    int24 internal constant TICK_SPACING = 10;
    int24 internal constant TICK_LO = -60_000;
    int24 internal constant TICK_HI = 60_000;
    int256 internal constant LIQUIDITY = 1e22;
    uint256 internal constant WARM_BLOCKS = 36;
    int256 internal constant SMOKE_EXACT_IN = -1e15;

    function run()
        external
        returns (
            IPoolManager manager,
            JitterHook hook,
            BlockhashEntropy entropy,
            PoolKey memory key,
            address swapRouter,
            address modifyLiquidityRouter
        )
    {
        requireChain(ANVIL_CHAIN_ID);

        address deployer = msg.sender;
        vm.startBroadcast();

        manager = new PoolManager(deployer);
        PoolSwapTest swap = new PoolSwapTest(manager);
        PoolModifyLiquidityTest modify = new PoolModifyLiquidityTest(manager);
        swapRouter = address(swap);
        modifyLiquidityRouter = address(modify);

        MockERC20 tokenA = new MockERC20("Jitter Token A", "JIT0", 18);
        MockERC20 tokenB = new MockERC20("Jitter Token B", "JIT1", 18);
        tokenA.mint(deployer, 1e30);
        tokenB.mint(deployer, 1e30);
        tokenA.approve(swapRouter, type(uint256).max);
        tokenB.approve(swapRouter, type(uint256).max);
        tokenA.approve(modifyLiquidityRouter, type(uint256).max);
        tokenB.approve(modifyLiquidityRouter, type(uint256).max);

        (Currency currency0, Currency currency1) = SortTokens.sort(tokenA, tokenB);

        entropy = new BlockhashEntropy();
        bytes32 salt;
        (hook, salt,) = deployHook(manager, IJitterEntropy(address(entropy)));

        key = PoolKey({
            currency0: currency0,
            currency1: currency1,
            fee: FEE,
            tickSpacing: TICK_SPACING,
            hooks: IHooks(address(hook))
        });
        manager.initialize(key, Constants.SQRT_PRICE_1_1);
        modify.modifyLiquidity(
            key,
            ModifyLiquidityParams({
                tickLower: TICK_LO, tickUpper: TICK_HI, liquidityDelta: LIQUIDITY, salt: bytes32(0)
            }),
            Constants.ZERO_BYTES
        );

        // Each call is its own broadcast tx. `--slow` + Anvil automine makes
        // that one block, which is what the EWMA needs. Pin gas: simulation
        // sees a single block (no fold) and otherwise underprices the fold path.
        for (uint256 i; i < WARM_BLOCKS; ++i) {
            hook.syncObservation{gas: 300_000}(key);
        }

        swap.swap(
            key,
            SwapParams({
                zeroForOne: true, amountSpecified: SMOKE_EXACT_IN, sqrtPriceLimitX96: TickMath.MIN_SQRT_PRICE + 1
            }),
            PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false}),
            Constants.ZERO_BYTES
        );

        vm.stopBroadcast();

        PoolId poolId = key.toId();

        console2.log("=== Jitter Anvil ===");
        console2.log("deployer", deployer);
        console2.log("poolManager", address(manager));
        console2.log("swapRouter", swapRouter);
        console2.log("modifyLiquidityRouter", modifyLiquidityRouter);
        console2.log("token0", Currency.unwrap(currency0));
        console2.log("token1", Currency.unwrap(currency1));
        logHook(hook, IJitterEntropy(address(entropy)), salt);
        console2.log("poolId", vm.toString(PoolId.unwrap(poolId)));

        string memory obj = "anvil";
        vm.serializeUint(obj, "chainId", block.chainid);
        vm.serializeAddress(obj, "deployer", deployer);
        vm.serializeAddress(obj, "poolManager", address(manager));
        vm.serializeAddress(obj, "swapRouter", swapRouter);
        vm.serializeAddress(obj, "modifyLiquidityRouter", modifyLiquidityRouter);
        vm.serializeAddress(obj, "token0", Currency.unwrap(currency0));
        vm.serializeAddress(obj, "token1", Currency.unwrap(currency1));
        vm.serializeAddress(obj, "entropy", address(entropy));
        vm.serializeString(obj, "entropyKind", "BlockhashEntropy");
        vm.serializeBytes32(obj, "salt", salt);
        vm.serializeBytes32(obj, "poolId", PoolId.unwrap(poolId));
        vm.serializeUint(obj, "fee", FEE);
        vm.serializeInt(obj, "tickSpacing", TICK_SPACING);
        string memory json = vm.serializeAddress(obj, "hook", address(hook));
        writeDeployment("./deployments/31337.json", json);
    }
}
