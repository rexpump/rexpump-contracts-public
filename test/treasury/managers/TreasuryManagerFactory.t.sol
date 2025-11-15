// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {TreasuryManagerFactory} from "@rexpump/treasury/managers/TreasuryManagerFactory.sol";

import {TreasuryManagerMock} from "test/mocks/TreasuryManagerMock.sol";
import {RexPumpTest} from "test/RexPumpTest.sol";


contract TreasuryManagerFactoryTest is RexPumpTest {

    /// Define some EOA addresses to test with
    address nonOwner = address(0x456);

    address managerImplementation;
    bytes data;

    function setUp() public {
        // Deploy our platform
        _deployPlatform();

        // Deploy a mocked manager implementation
        managerImplementation = address(new TreasuryManagerMock(address(treasuryManagerFactory), address(feeEscrowRegistry)));

        // Create some test data that we can pass
        data = abi.encode("Test initialization");
    }

    function test_approveManager() public {
        vm.expectEmit();
        emit TreasuryManagerFactory.ManagerImplementationApproved(managerImplementation);

        treasuryManagerFactory.approveManager(managerImplementation);
        assertTrue(treasuryManagerFactory.approvedManagerImplementation(managerImplementation));
    }

    function test_approveManager_notOwner() public {
        vm.startPrank(nonOwner);

        vm.expectRevert(UNAUTHORIZED);
        treasuryManagerFactory.approveManager(managerImplementation);

        vm.stopPrank();
    }

    function test_unapproveManager() public {
        treasuryManagerFactory.approveManager(managerImplementation);

        vm.expectEmit();
        emit TreasuryManagerFactory.ManagerImplementationUnapproved(managerImplementation);

        treasuryManagerFactory.unapproveManager(managerImplementation);
        vm.stopPrank();

        assertFalse(treasuryManagerFactory.approvedManagerImplementation(managerImplementation));
    }

    function test_unapproveManager_notOwner() public {
        vm.startPrank(nonOwner);

        vm.expectRevert(UNAUTHORIZED);
        treasuryManagerFactory.unapproveManager(managerImplementation);

        vm.stopPrank();
    }

    function test_unapproveManager_unknownManager() public {
        vm.expectRevert(TreasuryManagerFactory.UnknownManagerImplemention.selector);
        treasuryManagerFactory.unapproveManager(managerImplementation);

        vm.stopPrank();
    }

    function test_deployManager_notApproved() public {
        vm.expectRevert(TreasuryManagerFactory.UnknownManagerImplemention.selector);
        treasuryManagerFactory.deployManager(managerImplementation);
    }
}
