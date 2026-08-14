// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IJitterEntropy} from "./IJitterEntropy.sol";

/// @notice L1 / Ethereum Sepolia entropy. `request` only records the target.
///         `value` is `uint256(blockhash(target))` and reverts when that hash
///         is zero (current block, future block, or older than 256).
contract BlockhashEntropy is IJitterEntropy {
    mapping(bytes32 id => uint256 targetBlock) public targets;

    error EntropyNotReady();
    error TargetAlreadySet();
    error KTooSmall();

    function request(bytes32 id, uint256 targetBlock) external payable {
        if (targets[id] != 0) revert TargetAlreadySet();
        // A proposer has ~1 slot of lookahead. K=1 hands them the draw.
        if (targetBlock < block.number + 2) revert KTooSmall();
        targets[id] = targetBlock;
    }

    function ready(bytes32 id) public view returns (bool) {
        uint256 target = targets[id];
        return target != 0 && blockhash(target) != bytes32(0);
    }

    function value(bytes32 id) external view returns (uint256) {
        uint256 target = targets[id];
        bytes32 h = blockhash(target);
        if (target == 0 || h == 0) revert EntropyNotReady();
        return uint256(h);
    }
}
