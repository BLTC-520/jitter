// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {PoolObservation} from "../src/observation/PoolObservation.sol";

contract ObservationHarness {
    using PoolObservation for PoolObservation.State;

    PoolObservation.State public s;

    function observe(int24 tick) external {
        s.observe(tick);
    }

    function sigmaBps() external view returns (uint256) {
        return s.sigmaBps();
    }

    function efficiencyWad() external view returns (uint256) {
        return s.efficiencyWad();
    }

    function warmed() external view returns (bool) {
        return s.warmed();
    }

    function blocksObserved() external view returns (uint256) {
        return s.blocksObserved;
    }
}

contract JitterObservationTest is Test {
    ObservationHarness h;

    function setUp() public {
        h = new ObservationHarness();
        vm.roll(100);
        h.observe(0);
    }

    function test_T12_warmupRequiresNBlocks() public {
        for (uint256 i = 1; i <= 31; ++i) {
            vm.roll(100 + i);
            h.observe(int24(int256(i)));
        }
        assertFalse(h.warmed(), "31 completed blocks is cold");
        assertEq(h.blocksObserved(), 31);

        vm.roll(132);
        h.observe(32);
        assertTrue(h.warmed(), "32 completed blocks is warm");
        assertEq(h.blocksObserved(), 32);
    }

    function test_pureTrend_efficiencyGoesToOne() public {
        int24 tick = 0;
        for (uint256 i = 1; i <= 64; ++i) {
            vm.roll(100 + i);
            tick += 10;
            h.observe(tick);
        }
        assertTrue(h.warmed());
        uint256 eff = h.efficiencyWad();
        emit log_named_uint("trend efficiency", eff);
        emit log_named_uint("trend sigma", h.sigmaBps());
        emit log_named_uint("blocks", h.blocksObserved());
        assertGt(eff, 0.95e18);
        assertApproxEqAbs(h.sigmaBps(), 10, 1);
    }

    function test_meanRevert_efficiencyGoesToZero() public {
        // Round-trip inside each block: net=0, abs=20 → efficiency → 0.
        for (uint256 i = 1; i <= 64; ++i) {
            vm.roll(100 + i);
            h.observe(10);
            h.observe(0);
        }
        assertTrue(h.warmed());
        assertLt(h.efficiencyWad(), 0.15e18);
    }

    function test_sameBlockDoesNotFold() public {
        h.observe(5);
        h.observe(9);
        assertEq(h.blocksObserved(), 0);
        assertFalse(h.warmed());
        vm.roll(101);
        h.observe(9);
        assertEq(h.blocksObserved(), 1);
    }
}
