// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {console2} from "forge-std/Script.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";

import {JitterDeployBase} from "./JitterDeployBase.sol";
import {Addresses} from "../src/deploy/Addresses.sol";
import {JitterHook} from "../src/JitterHook.sol";
import {PythEntropy} from "../src/entropy/PythEntropy.sol";
import {IJitterEntropy} from "../src/entropy/IJitterEntropy.sol";

/// @notice Unichain Sepolia: PythEntropy adapter + mined JitterHook against the canonical PoolManager.
///         `PythEntropy.request` still reverts (`NotWired`) until D9. Do not send live commits here.
///
///         PYTH_ENTROPY must be the Unichain Sepolia Entropy proxy from
///         https://docs.pyth.network/entropy/chainlist
///
///         forge script script/DeployUnichain.s.sol:DeployUnichain --rpc-url $UNICHAIN_SEPOLIA_RPC_URL --broadcast --private-key $PRIVATE_KEY --verify
contract DeployUnichain is JitterDeployBase {
    uint256 internal constant UNICHAIN_SEPOLIA_CHAIN_ID = 1301;

    function run() external returns (JitterHook hook, PythEntropy entropy) {
        requireChain(UNICHAIN_SEPOLIA_CHAIN_ID);

        address pm = vm.envOr("POOL_MANAGER", Addresses.UNICHAIN_SEPOLIA_POOL_MANAGER);
        if (pm.code.length == 0) revert NoCode(pm);

        address pyth = vm.envAddress("PYTH_ENTROPY");
        address provider = vm.envOr("PYTH_PROVIDER", Addresses.PYTH_ENTROPY_TESTNET_PROVIDER);

        address deployer = msg.sender;
        vm.startBroadcast();
        entropy = new PythEntropy(pyth, provider);
        bytes32 salt;
        (hook, salt,) = deployHook(IPoolManager(pm), IJitterEntropy(address(entropy)));
        vm.stopBroadcast();

        console2.log("=== Jitter Unichain Sepolia ===");
        console2.log("deployer", deployer);
        console2.log("poolManager", pm);
        console2.log("pythEntropy", pyth);
        console2.log("pythProvider", provider);
        logHook(hook, IJitterEntropy(address(entropy)), salt);
        console2.log("WARNING: PythEntropy.request is NotWired (D9). Adapter is a stub.");

        string memory obj = "unichain";
        vm.serializeUint(obj, "chainId", block.chainid);
        vm.serializeAddress(obj, "deployer", deployer);
        vm.serializeAddress(obj, "poolManager", pm);
        vm.serializeAddress(obj, "entropy", address(entropy));
        vm.serializeAddress(obj, "pythEntropy", pyth);
        vm.serializeAddress(obj, "pythProvider", provider);
        vm.serializeString(obj, "entropyKind", "PythEntropy");
        vm.serializeBytes32(obj, "salt", salt);
        string memory json = vm.serializeAddress(obj, "hook", address(hook));
        writeDeployment("./deployments/1301.json", json);
    }
}
