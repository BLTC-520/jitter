// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IJitterEntropy} from "./IJitterEntropy.sol";

/// @notice Unichain Sepolia adapter. Trust model: Pyth provider liveness plus
///         reveal delay. Not equivalent to BlockhashEntropy.
///         D9: wire requestV2 / callback from the Pyth entropy Solidity SDK.
///         Pin the Unichain Sepolia Entropy proxy from the Pyth chainlist
///         before deploying.
contract PythEntropy is IJitterEntropy {
    address public immutable entropy;
    address public immutable provider;

    mapping(bytes32 id => uint64 sequence) public sequences;
    mapping(bytes32 id => uint256 revealed) public revealed;

    error NotWired();
    error EntropyNotReady();

    constructor(address entropy_, address provider_) {
        entropy = entropy_;
        provider = provider_;
    }

    function request(bytes32, uint256) external payable {
        revert NotWired();
    }

    function ready(bytes32 id) external view returns (bool) {
        return revealed[id] != 0;
    }

    function value(bytes32 id) external view returns (uint256) {
        uint256 v = revealed[id];
        if (v == 0) revert EntropyNotReady();
        return v;
    }
}
