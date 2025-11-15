// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {RexPumpTest} from "./RexPumpTest.sol";
import {AnyRexPump} from "@rexpump/AnyRexPump.sol";

contract AnyRexPumpTest is RexPumpTest {
    constructor () {
        // Deploy our platform
        _deployPlatform();
    }

    function test_setMemecoinTreasuryImplementation_RevertsForNonOwner(address _caller) public {
        vm.assume(_caller != rexpump.owner());

        vm.expectRevert(UNAUTHORIZED);
        vm.prank(_caller);
        anyRexPump.setMemecoinTreasuryImplementation(address(0));
    }

    function test_setMemecoinTreasuryImplementation_SuccessIfOwner(address _newImplementation) public {
        vm.expectEmit();
        emit AnyRexPump.MemecoinTreasuryImplementationUpdated(_newImplementation);
        anyRexPump.setMemecoinTreasuryImplementation(_newImplementation);
    }
}
