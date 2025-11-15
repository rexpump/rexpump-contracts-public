// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {RexPumpTest} from "./RexPumpTest.sol";
import {RexPump} from "@rexpump/RexPump.sol";

contract RexPumpContractTest is RexPumpTest {
    constructor () {
        // Deploy our platform
        _deployPlatform();
    }

    function test_setMemecoinImplementation_RevertsForNonOwner(address _caller) public {
        vm.assume(_caller != rexpump.owner());

        vm.expectRevert(UNAUTHORIZED);
        vm.prank(_caller);
        rexpump.setMemecoinImplementation(address(0));
    }

    function test_setMemecoinImplementation_SuccessIfOwner(address _newImplementation) public {
        vm.expectEmit();
        emit RexPump.MemecoinImplementationUpdated(_newImplementation);
        rexpump.setMemecoinImplementation(_newImplementation);
    }

    function test_setMemecoinTreasuryImplementation_RevertsForNonOwner(address _caller) public {
        vm.assume(_caller != rexpump.owner());

        vm.expectRevert(UNAUTHORIZED);
        vm.prank(_caller);
        rexpump.setMemecoinTreasuryImplementation(address(0));
    }

    function test_setMemecoinTreasuryImplementation_SuccessIfOwner(address _newImplementation) public {
        vm.expectEmit();
        emit RexPump.MemecoinTreasuryImplementationUpdated(_newImplementation);
        rexpump.setMemecoinTreasuryImplementation(_newImplementation);
    }
}
