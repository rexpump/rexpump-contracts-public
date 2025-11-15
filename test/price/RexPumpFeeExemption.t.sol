// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {RexPumpFeeExemption} from "@rexpump/price/RexPumpFeeExemption.sol";

import {RexPumpTest} from "../RexPumpTest.sol";


contract RexPumpFeeExemptionTest is RexPumpTest {

    address owner = address(0x123);
    address nonOwner = address(0x456);

    function setUp() public {
        _deployPlatform();
    }

    function test_CanSetFeeExemption(address _beneficiary, bool _excluded) public {
        vm.expectEmit();
        emit RexPumpFeeExemption.FeeExemptionUpdated(_beneficiary, _excluded);

        rexpumpFeeExemption.setFeeExemption(_beneficiary, _excluded);

        assertEq(rexpumpFeeExemption.feeExcluded(_beneficiary), _excluded);
    }

    function test_CannotSetFeeExemption_IfNotOwner(address _caller) public {
        vm.assume(_caller != address(this));

        vm.startPrank(_caller);

        vm.expectRevert(UNAUTHORIZED);
        rexpumpFeeExemption.setFeeExemption(_caller, true);

        vm.stopPrank();
    }

}
