// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

interface IJitterEntropy {
    function request(bytes32 id, uint256 targetBlock) external payable;
    function ready(bytes32 id) external view returns (bool);
    function value(bytes32 id) external view returns (uint256);
}
