// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {JitterMath} from "../params/JitterMath.sol";

/// @notice Per-pool tick accumulators. One field per slot — library writes
///         to packed structs via storage pointers are easy to get wrong.
library PoolObservation {
    uint32 internal constant N = 32;
    uint256 internal constant WAD = 1e18;

    struct State {
        int256 lastTick;
        uint256 lastBlock;
        int256 blockNet;
        uint256 blockAbs;
        uint256 ewmaVar;
        uint256 ewmaNet;
        uint256 ewmaAbs;
        uint256 blocksObserved;
        bool initialized;
    }

    function observe(State storage self, int24 tick) internal {
        if (!self.initialized) {
            self.lastTick = tick;
            self.lastBlock = block.number;
            self.initialized = true;
            return;
        }

        if (block.number != self.lastBlock) {
            _fold(self);
            self.blockNet = 0;
            self.blockAbs = 0;
            self.lastBlock = block.number;
            unchecked {
                ++self.blocksObserved;
            }
        }

        int256 dt = int256(tick) - self.lastTick;
        self.blockNet += dt;
        self.blockAbs += dt < 0 ? uint256(-dt) : uint256(dt);
        self.lastTick = tick;
    }

    function sigmaBps(State storage self) internal view returns (uint256) {
        return JitterMath.sqrt(self.ewmaVar / WAD);
    }

    function sigmaWad(State storage self) internal view returns (uint256) {
        return JitterMath.sqrt(self.ewmaVar) * 1e9;
    }

    function efficiencyWad(State storage self) internal view returns (uint256) {
        if (self.ewmaAbs == 0) return 0;
        return (self.ewmaNet * WAD) / self.ewmaAbs;
    }

    function warmed(State storage self) internal view returns (bool) {
        return self.blocksObserved >= N;
    }

    function _fold(State storage self) private {
        uint256 netAbs = self.blockNet < 0 ? uint256(-self.blockNet) : uint256(self.blockNet);
        uint256 sampleVar = uint256(self.blockNet * self.blockNet);
        self.ewmaVar = _ewma(self.ewmaVar, sampleVar);
        self.ewmaNet = _ewma(self.ewmaNet, netAbs);
        self.ewmaAbs = _ewma(self.ewmaAbs, self.blockAbs);
    }

    /// @dev EWMA stored at WAD scale so samples smaller than N are not truncated to 0.
    function _ewma(uint256 oldWad, uint256 sample) private pure returns (uint256) {
        return ((uint256(N - 1) * oldWad) + sample * WAD) / N;
    }
}
