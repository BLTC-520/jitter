// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Script, console2} from "forge-std/Script.sol";
import {Hooks} from "v4-core/libraries/Hooks.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {HookMiner} from "v4-periphery/utils/HookMiner.sol";

import {JitterHook} from "../src/JitterHook.sol";
import {IJitterEntropy} from "../src/entropy/IJitterEntropy.sol";

/// @notice Shared CREATE2 mine + deploy for Jitter. Forge scripts send
///         `new Contract{salt}` through Arachnid's factory at CREATE2_FACTORY,
///         so mining MUST use that address — not the broadcast EOA.
abstract contract JitterDeployBase is Script {
    error Create2FactoryMissing();
    error HookAddressMismatch(address predicted, address actual);
    error HookFlagsMismatch(uint160 expected, uint160 actual);
    error WrongChain(uint256 expected, uint256 actual);
    error NoCode(address target);

    function hookFlags() public pure returns (uint160) {
        return uint160(
            Hooks.AFTER_INITIALIZE_FLAG | Hooks.BEFORE_SWAP_FLAG | Hooks.AFTER_SWAP_FLAG
                | Hooks.BEFORE_SWAP_RETURNS_DELTA_FLAG
        );
    }

    function requireChain(uint256 expected) internal view {
        if (block.chainid != expected) revert WrongChain(expected, block.chainid);
    }

    function requireCreate2Factory() internal view {
        if (CREATE2_FACTORY.code.length == 0) revert Create2FactoryMissing();
    }

    function deployHook(IPoolManager manager, IJitterEntropy entropy)
        internal
        returns (JitterHook hook, bytes32 salt, address predicted)
    {
        requireCreate2Factory();
        bytes memory ctor = abi.encode(manager, entropy);
        uint160 flags = hookFlags();
        (predicted, salt) = HookMiner.find(CREATE2_FACTORY, flags, type(JitterHook).creationCode, ctor);
        hook = new JitterHook{salt: salt}(manager, entropy);
        if (address(hook) != predicted) revert HookAddressMismatch(predicted, address(hook));
        if (hook.flags() != flags) revert HookFlagsMismatch(flags, hook.flags());
    }

    function writeDeployment(string memory path, string memory json) internal {
        vm.writeJson(json, path);
        console2.log("wrote", path);
    }

    function logHook(JitterHook hook, IJitterEntropy entropy, bytes32 salt) internal view {
        console2.log("entropy", address(entropy));
        console2.log("hook   ", address(hook));
        console2.log("salt   ", vm.toString(salt));
        console2.log("flags  ", hook.flags());
        console2.log("pm     ", address(hook.poolManager()));
    }
}
