// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Script, console2} from "forge-std/Script.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {PoolId} from "v4-core/types/PoolId.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";

/// @notice View helper: forge script script/ReadFeeGrowth.s.sol:ReadFeeGrowth --sig 'run(address,bytes32)' <pm> <poolId> --rpc-url $RPC
contract ReadFeeGrowth is Script {
    using StateLibrary for IPoolManager;

    function run(address pm, bytes32 poolId) external view {
        (uint256 g0, uint256 g1) = IPoolManager(pm).getFeeGrowthGlobals(PoolId.wrap(poolId));
        console2.log("feeGrowthGlobal0", g0);
        console2.log("feeGrowthGlobal1", g1);
    }
}
