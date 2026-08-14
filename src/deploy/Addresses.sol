// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

/// @notice Canonical v4 addresses from https://developers.uniswap.org/docs/protocols/v4/deployments
///         (fetched 2026-08-14). Addresses are not the same across chains.
library Addresses {
    // --- Ethereum Sepolia (11155111) ---
    address internal constant SEPOLIA_POOL_MANAGER = 0xE03A1074c86CFeDd5C142C4F04F1a1536e203543;
    address internal constant SEPOLIA_UNIVERSAL_ROUTER = 0x3A9D48AB9751398BbFa63ad67599Bb04e4BdF98b;
    address internal constant SEPOLIA_POSITION_MANAGER = 0x429ba70129df741B2Ca2a85BC3A2a3328e5c09b4;
    address internal constant SEPOLIA_STATE_VIEW = 0xE1Dd9c3fA50EDB962E442f60DfBc432e24537E4C;
    address internal constant SEPOLIA_QUOTER = 0x61B3f2011A92d183C7dbaDBdA940a7555Ccf9227;
    address internal constant SEPOLIA_PERMIT2 = 0x000000000022D473030F116dDEE9F6B43aC78BA3;

    // --- Unichain Sepolia (1301) ---
    address internal constant UNICHAIN_SEPOLIA_POOL_MANAGER = 0x00B036B58a818B1BC34d502D3fE730Db729e62AC;
    address internal constant UNICHAIN_SEPOLIA_UNIVERSAL_ROUTER = 0xf70536B3bcC1bD1a972dc186A2cf84cC6da6Be5D;
    address internal constant UNICHAIN_SEPOLIA_POSITION_MANAGER = 0xf969Aee60879C54bAAed9F3eD26147Db216Fd664;
    address internal constant UNICHAIN_SEPOLIA_STATE_VIEW = 0xc199F1072a74D4e905ABa1A84d9a45E2546B6222;
    address internal constant UNICHAIN_SEPOLIA_QUOTER = 0x56DCD40A3F2d466F48e7F48bDBE5Cc9B92Ae4472;
    address internal constant UNICHAIN_SEPOLIA_PERMIT2 = 0x000000000022D473030F116dDEE9F6B43aC78BA3;

    // Pyth Entropy v2 default *testnet* provider (all testnets).
    // Per-chain Entropy contract addresses are JS-rendered on the chainlist
    // page; D9 must pin the Unichain Sepolia Entropy proxy from that table
    // (or from `cast` against a known deployment) before shipping PythEntropy.
    address internal constant PYTH_ENTROPY_TESTNET_PROVIDER = 0x6CC14824Ea2918f5De5C2f75A9Da968ad4BD6344;
}
