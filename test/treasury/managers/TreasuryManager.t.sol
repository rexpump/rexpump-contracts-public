// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import {PoolId} from "@uniswap/v4-core/src/types/PoolId.sol";

import {ClosedPermissions} from "@rexpump/treasury/permissions/Closed.sol";
import {FeeEscrow} from "@rexpump/escrows/FeeEscrow.sol";
import {PositionManager} from "@rexpump/PositionManager.sol";
import {RevenueManager} from "@rexpump/treasury/managers/RevenueManager.sol";
import {TreasuryManager} from "@rexpump/treasury/managers/TreasuryManager.sol";
import {WhitelistedPermissions} from "@rexpump/treasury/permissions/Whitelisted.sol";

import {ITreasuryManager} from "@rexpump-interfaces/ITreasuryManager.sol";
import {ITreasuryManagerFactory} from "@rexpump-interfaces/ITreasuryManagerFactory.sol";

import {RexPumpTest} from "test/RexPumpTest.sol";

/**
 * Tests core TreasuryManager functionality, using the RevenueManager as an example.
 */
contract TreasuryManagerTest is RexPumpTest {

    /// Set our treasury manager contracts
    RevenueManager revenueManager;

    /// Set our permissions contracts
    address closedPermissions;
    address whitelistedPermissions;

    /// Define some useful testing addresses
    address payable internal owner = payable(address(0x123));

    function setUp() public {
        // Deploy our platform
        _deployPlatform();

        address managerImplementation = address(new RevenueManager(address(treasuryManagerFactory), address(feeEscrowRegistry)));
        treasuryManagerFactory.approveManager(managerImplementation);

        // Deploy our {RevenueManager} implementation and initialize
        address payable implementation = treasuryManagerFactory.deployAndInitializeManager({
            _managerImplementation: managerImplementation,
            _owner: owner,
            _data: abi.encode(
                RevenueManager.InitializeParams(owner, 50_00)
            )
        });

        // Set our revenue manager
        revenueManager = RevenueManager(implementation);

        // Deploy our permissions contracts as the owner address
        vm.startPrank(owner);
        closedPermissions = address(new ClosedPermissions());
        whitelistedPermissions = address(new WhitelistedPermissions(ITreasuryManagerFactory(treasuryManagerFactory)));
        vm.stopPrank();

        // Confirm that the default permissions are set to open
        assertEq(address(revenueManager.permissions()), address(0));
    }

    function test_ManagerOwner_CanDepositWhenOpen() public {
        // Confirm that the owner can deposit a token without error
        _depositToken(owner, false);
    }

    function test_ManagerOwner_CanDepositWhenProtected() public {
        // Set the group permissions to protected
        _setPermissions(whitelistedPermissions);

        // Confirm that the owner can deposit a token without error
        _depositToken(owner, false);
    }

    function test_ManagerOwner_CanDepositWhenClosed() public {
        // Set the group permissions to closed
        _setPermissions(closedPermissions);

        // Confirm that the owner can deposit a token without error
        _depositToken(owner, false);
    }

    function test_Creator_CanDepositWhenOpen(address _caller, bool _approved) public {
        // Ensure that the caller is not the zero address
        vm.assume(_caller != address(0));

        // Approve our creator if the fuzzing requests it
        if (_approved) {
            _approveCreator(_caller);
        }

        // Confirm that a creator that is either approved or unapproved can deposit a
        // token without error.
        _depositToken(_caller, false);
    }

    function test_Creator_Whitelisted_CanDepositWhenProtected(address _caller) public {
        // Ensure that the caller is not the zero address
        vm.assume(_caller != address(0));

        // Approve our creator
        _approveCreator(_caller);

        // Set the group permissions to protected
        _setPermissions(whitelistedPermissions);

        // Confirm that an creator that is approved can deposit a token without error
        _depositToken(_caller, false);
    }

    function test_Creator_NotWhitelisted_CannotDepositWhenProtected(address _caller) public {
        // Ensure that the caller is not the owner, as this would bypass the approval requirement
        vm.assume(_caller != owner);

        // Ensure that the caller is not the zero address
        vm.assume(_caller != address(0));

        // Set the group permissions to protected
        _setPermissions(whitelistedPermissions);

        // Confirm that a creator that is not approved cannot deposit a token, and throws an error
        _depositToken(_caller, true);
    }

    function test_Creator_CannotApproveCreatorsIfNotManagerOwner(address _caller) public {
        // Ensure that the caller is not the owner
        vm.assume(_caller != owner);

        // Ensure that the caller is not the zero address
        vm.assume(_caller != address(0));

        // Build an array of creators to approve
        address[] memory _creators = new address[](3);
        _creators[0] = address(0x123);
        _creators[1] = address(0x456);
        _creators[2] = address(0x789);

        vm.startPrank(_caller);

        // We should be reverted when trying to set the approved creators with anyone other than
        // the approved manager owner address.
        vm.expectRevert(UNAUTHORIZED);
        WhitelistedPermissions(whitelistedPermissions).setApprovedCreators(address(revenueManager), _creators, true);

        vm.stopPrank();
    }

    function test_Creator_CannotDepositWhenClosed(address _caller, bool _approved) public {
        // Ensure that the caller is not the owner, as this would bypass the approval requirement
        vm.assume(_caller != owner);

        // Ensure that the caller is not the zero address
        vm.assume(_caller != address(0));

        // Approve our creator if the fuzzing requests it
        if (_approved) {
            _approveCreator(_caller);
        }

        // Set the group permissions to closed
        _setPermissions(closedPermissions);

        // Confirm that a creator that is either approved or unapproved cannot deposit a token, and
        // throws an error.
        _depositToken(_caller, true);

    }

    function test_CanSetPermissionsIfManagerOwner() public {
        _setPermissions(whitelistedPermissions);
        _setPermissions(closedPermissions);
        _setPermissions(address(0));
    }

    function test_CannotSetPermissionsIfNotManagerOwner(address _caller) public {
        // Ensure that the caller is not the owner
        vm.assume(_caller != owner);

        vm.startPrank(_caller);

        // We should be reverted when trying to set the group permissions with anyone other than
        // the approved manager owner address.
        vm.expectRevert(abi.encodeWithSelector(TreasuryManager.NotManagerOwner.selector, _caller));
        revenueManager.setPermissions(whitelistedPermissions);

        vm.stopPrank();
    }

    function test_CanSetApprovedCreatorsIfManagerOwner() public {
        // Set our group to protected, so that all of our creators aren't just returned
        // as valid.
        _setPermissions(whitelistedPermissions);

        // Build an array of creators to approve
        address[] memory _creators = new address[](3);
        _creators[0] = address(0x123);
        _creators[1] = address(0x456);
        _creators[2] = address(0x789);

        // Ensure that the creators are approved
        assertEq(revenueManager.isValidCreator(_creators[0], ""), true);
        assertEq(revenueManager.isValidCreator(_creators[1], ""), false);
        assertEq(revenueManager.isValidCreator(_creators[2], ""), false);

        // Ensure that the event is emitted
        vm.expectEmit();
        emit WhitelistedPermissions.ApprovedCreatorAdded(address(revenueManager), _creators[0]);
        emit WhitelistedPermissions.ApprovedCreatorAdded(address(revenueManager), _creators[1]);
        emit WhitelistedPermissions.ApprovedCreatorAdded(address(revenueManager), _creators[2]);

        // Set the approved creators
        vm.prank(owner, owner);
        WhitelistedPermissions(whitelistedPermissions).setApprovedCreators(address(revenueManager), _creators, true);

        // Ensure that the creators are approved
        assertEq(revenueManager.isValidCreator(_creators[0], ""), true);
        assertEq(revenueManager.isValidCreator(_creators[1], ""), true);
        assertEq(revenueManager.isValidCreator(_creators[2], ""), true);

        // Test some creators that were not approved
        assertEq(revenueManager.isValidCreator(address(0xAAA), ""), false);
        assertEq(revenueManager.isValidCreator(address(0xBBB), ""), false);
        assertEq(revenueManager.isValidCreator(address(0xCCC), ""), false);

        // We can now remove some of the creators
        vm.expectEmit();
        emit WhitelistedPermissions.ApprovedCreatorRemoved(address(revenueManager), _creators[0]);
        emit WhitelistedPermissions.ApprovedCreatorRemoved(address(revenueManager), _creators[1]);
        emit WhitelistedPermissions.ApprovedCreatorRemoved(address(revenueManager), _creators[2]);

        // Remove the creators
        vm.prank(owner, owner);
        WhitelistedPermissions(whitelistedPermissions).setApprovedCreators(address(revenueManager), _creators, false);

        // Ensure that the creators are not approved
        assertEq(revenueManager.isValidCreator(_creators[0], ""), true);
        assertEq(revenueManager.isValidCreator(_creators[1], ""), false);
        assertEq(revenueManager.isValidCreator(_creators[2], ""), false);
    }

    function test_CannotSetApprovedCreatorsIfNotManagerOwner(address _caller) public {
        // Ensure that the caller is not the owner
        vm.assume(_caller != owner);

        vm.startPrank(_caller);

        // Build an array of creators to approve
        address[] memory _creators = new address[](3);
        _creators[0] = address(0x123);
        _creators[1] = address(0x456);
        _creators[2] = address(0x789);

        // We should be reverted when trying to set the approved creators with anyone other than
        // the approved manager owner address.
        vm.expectRevert(UNAUTHORIZED);
        WhitelistedPermissions(whitelistedPermissions).setApprovedCreators(address(revenueManager), _creators, true);

        vm.stopPrank();
    }

    function test_Owner_CanDepositApprovedTokenWithAnyPermissions() public {
        // Set the group permissions to closed
        _setPermissions(closedPermissions);

        // RexPump a token as a third party, non-approved creator
        address creator = address(0x1234567890);
        vm.startPrank(creator);

        uint256 tokenId = _createERC721(creator);
        rexpump.approve(address(revenueManager), tokenId);

        // Confirm that we cannot deposit the token as the creator
        vm.expectRevert(abi.encodeWithSelector(TreasuryManager.InvalidCreator.selector, creator));
        revenueManager.deposit({
            _rexpumpToken: ITreasuryManager.RexPumpToken(rexpump, tokenId),
            _creator: creator,
            _data: abi.encode("")
        });

        vm.stopPrank();

        // However, we can now deposit the token as the owner as it is approved to be deposited
        // by the creator and the owner bypasses the `isValidCreator` check in the permissions contract.
        vm.startPrank(owner, owner);
        revenueManager.deposit({
            _rexpumpToken: ITreasuryManager.RexPumpToken(rexpump, tokenId),
            _creator: creator,
            _data: abi.encode("")
        });
        vm.stopPrank();
    }

    function test_CanClaimFeesFromMultipleFeeEscrows() public {
        // Set up 4 mock fee escrows with different amounts
        // 3 out of 4 should have fees, 1 should have 0
        uint256[] memory feeAmounts = new uint256[](4);
        feeAmounts[0] = 1 ether;    // 1 ETH
        feeAmounts[1] = 2.5 ether;  // 2.5 ETH
        feeAmounts[2] = 0;          // 0 ETH (no fees)
        feeAmounts[3] = 0.5 ether;  // 0.5 ETH

        // Expected total: 1 + 2.5 + 0 + 0.5 = 4 ETH
        uint256 expectedTotal = 4 ether;

        // We need to provide sufficient nativeToken to the test contract to cover the total amount of fees
        deal(address(nativeToken), expectedTotal);

        // For this test, we remove the default {FeeEscrow} that is added to the {FeeEscrowRegistry}
        vm.prank(feeEscrowRegistry.owner());
        feeEscrowRegistry.removeFeeEscrow(address(feeEscrow));

        // Deploy mock fee escrows
        FeeEscrow[] memory mockEscrows = new FeeEscrow[](4);
        for (uint256 i = 0; i < 4; ++i) {
            mockEscrows[i] = new FeeEscrow(address(nativeToken), address(indexer));

            // Mint nativeToken to the test contract that will be sent to the FeeEscrow
            deal(address(nativeToken), address(this), feeAmounts[i]);
            IERC20(address(nativeToken)).approve(address(mockEscrows[i]), feeAmounts[i]);

            mockEscrows[i].allocateFees(
                PoolId.wrap(bytes32("1")),  // The specific PoolId is not important
                address(revenueManager),
                feeAmounts[i]
            );

            // Add the escrow to the registry
            vm.prank(feeEscrowRegistry.owner());
            feeEscrowRegistry.addFeeEscrow(address(mockEscrows[i]), false);
        }

        // Verify all escrows are registered
        address[] memory registeredEscrows = feeEscrowRegistry.feeEscrows();
        assertEq(registeredEscrows.length, 4);

        // The recipient will be our RevenueManager contract, so that we can make our claim call
        address recipient = address(revenueManager);

        // Call the test registry's withdrawFees function directly. It doesn't actually matter that we don't
        // have any claim over any of the fees.
        revenueManager.claim();

        // Verify that the RevenueManager withdrew the correct total amount
        assertEq(payable(recipient).balance, expectedTotal);
    }

    function _setPermissions(address _permissions) internal {
        vm.startPrank(owner);

        // Ensure that the event is emitted
        vm.expectEmit();
        emit TreasuryManager.PermissionsUpdated(_permissions);

        // Set the permission for the group
        revenueManager.setPermissions(_permissions);

        // Ensure that the permissions are set correctly
        assertEq(address(revenueManager.permissions()), _permissions);

        vm.stopPrank();
    }

    function _approveCreator(address _creator) internal {
        vm.startPrank(owner);

        // Set the approved creator
        address[] memory _creators = new address[](1);
        _creators[0] = _creator;
        WhitelistedPermissions(whitelistedPermissions).setApprovedCreators(address(revenueManager), _creators, true);

        vm.stopPrank();
    }

    function _createERC721(address _recipient) internal returns (uint256 tokenId_) {
        // RexPump another memecoin to mint a tokenId
        address memecoin = positionManager.rexpump(
            PositionManager.RexPumpParams({
                name: "Token Name",
                symbol: "TOKEN",
                tokenUri: "https://rexpump.gg/",
                initialTokenFairLaunch: supplyShare(50),
                fairLaunchDuration: 30 minutes,
                premineAmount: 0,
                creator: _recipient,
                creatorFeeAllocation: 0,
                rexpumpAt: 0,
                initialPriceParams: abi.encode(""),
                feeCalculatorParams: abi.encode(1_000)
            })
        );

        // Get the tokenId from the memecoin address
        return rexpump.tokenId(memecoin);
    }

    function _depositToken(address _creator, bool _expectError) internal returns (uint256 tokenId_) {
        // Set the `msg.sender` and `tx.origin` to the creator
        vm.startPrank(_creator, _creator);

        // RexPump another memecoin to mint a tokenId
        tokenId_ = _createERC721(_creator);
        rexpump.approve(address(revenueManager), tokenId_);

        if (_expectError) {
            vm.expectRevert(abi.encodeWithSelector(TreasuryManager.InvalidCreator.selector, _creator));
        }

        // Deposit each of our tokens to a range of user EOAs
        revenueManager.deposit({
            _rexpumpToken: ITreasuryManager.RexPumpToken(rexpump, tokenId_),
            _creator: _creator,
            _data: abi.encode("")
        });

        vm.stopPrank();
    }

}
