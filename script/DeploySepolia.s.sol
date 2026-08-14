// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {console2} from "forge-std/Script.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";

import {JitterDeployBase} from "./JitterDeployBase.sol";
import {Addresses} from "../src/deploy/Addresses.sol";
import {JitterHook} from "../src/JitterHook.sol";
import {BlockhashEntropy} from "../src/entropy/BlockhashEntropy.sol";
import {IJitterEntropy} from "../src/entropy/IJitterEntropy.sol";

/// @notice Ethereum Sepolia: BlockhashEntropy + mined JitterHook against the canonical PoolManager.
///         Does not initialize a pool — any PoolKey that names this hook can do that later.
///
///         forge script script/DeploySepolia.s.sol:DeploySepolia --rpc-url $SEPOLIA_RPC_URL --broadcast --private-key $PRIVATE_KEY --verify
contract DeploySepolia is JitterDeployBase {
    uint256 internal constant SEPOLIA_CHAIN_ID = 11155111;

    function run() external returns (JitterHook hook, BlockhashEntropy entropy) {
        requireChain(SEPOLIA_CHAIN_ID);

        address pm = vm.envOr("POOL_MANAGER", Addresses.SEPOLIA_POOL_MANAGER);
        if (pm.code.length == 0) revert NoCode(pm);

        address deployer = msg.sender;
        vm.startBroadcast();
        entropy = new BlockhashEntropy();
        bytes32 salt;
        (hook, salt,) = deployHook(IPoolManager(pm), IJitterEntropy(address(entropy)));
        vm.stopBroadcast();

        console2.log("=== Jitter Sepolia ===");
        console2.log("deployer", deployer);
        console2.log("poolManager", pm);
        logHook(hook, IJitterEntropy(address(entropy)), salt);

        string memory obj = "sepolia";
        vm.serializeUint(obj, "chainId", block.chainid);
        vm.serializeAddress(obj, "deployer", deployer);
        vm.serializeAddress(obj, "poolManager", pm);
        vm.serializeAddress(obj, "entropy", address(entropy));
        vm.serializeString(obj, "entropyKind", "BlockhashEntropy");
        vm.serializeBytes32(obj, "salt", salt);
        string memory json = vm.serializeAddress(obj, "hook", address(hook));
        writeDeployment("./deployments/11155111.json", json);
    }
}
