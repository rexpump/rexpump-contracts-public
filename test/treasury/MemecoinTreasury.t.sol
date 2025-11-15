// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";

import {BlankAction} from "@rexpump/treasury/actions/Blank.sol";
import {MemecoinTreasury} from "@rexpump/treasury/MemecoinTreasury.sol";
import {PositionManager} from "@rexpump/PositionManager.sol";

import {RexPumpTest} from "../RexPumpTest.sol";


contract MemecoinTreasuryTest is RexPumpTest {

    using PoolIdLibrary for PoolKey;

    BlankAction internal blankAction;
    MemecoinTreasury internal memecoinTreasury;

    address internal token;

    constructor () {
        // Deploy our platform
        _deployPlatform();

        // Register our blank action
        blankAction = new BlankAction();

        token = positionManager.rexpump(
            PositionManager.RexPumpParams({
                name: "Token Name",
                symbol: "TOKEN",
                tokenUri: "https://rexpump.gg/",
                initialTokenFairLaunch: supplyShare(10),
                fairLaunchDuration: 30 minutes,
                premineAmount: 0,
                creator: address(this),
                creatorFeeAllocation: 50_00,
                rexpumpAt: 0,
                initialPriceParams: abi.encode(""),
                feeCalculatorParams: abi.encode(1_000)
            })
        );

        // Load our MemecoinTreasury
        memecoinTreasury = MemecoinTreasury(rexpump.memecoinTreasury(1));
    }

    function test_CanExecuteAction(bytes memory _data) public {
        // Approve the action
        actionManager.approveAction(address(blankAction));

        PoolKey memory poolKey = positionManager.poolKey(token);

        // Execute the action
        vm.expectEmit();
        emit MemecoinTreasury.ActionExecuted(address(blankAction), poolKey, _data);
        memecoinTreasury.executeAction(address(blankAction), _data);
    }

    function test_CannotExecuteUnapprovedAction(bytes memory _data) public {
        // Execute the action
        vm.expectRevert(MemecoinTreasury.ActionNotApproved.selector);
        memecoinTreasury.executeAction(address(blankAction), _data);
    }

    function test_CannotExecuteActionWithoutTokenHolding(address _caller, bytes memory _data) public {
        vm.assume(_caller != address(this));

        // Approve the action
        actionManager.approveAction(address(blankAction));

        vm.startPrank(_caller);

        // Execute the action
        vm.expectRevert(UNAUTHORIZED);
        memecoinTreasury.executeAction(address(blankAction), _data);

        vm.stopPrank();
    }

    function test_CanClaimFees_NoFlthAdded() public {
        // Record initial balance
        uint256 initialBalance = WETH.balanceOf(address(memecoinTreasury));

        // Call claimFees
        memecoinTreasury.claimFees();

        // Check that ETH balance has not changed
        assertEq(
            WETH.balanceOf(address(memecoinTreasury)),
            initialBalance,
            "ETH should not have been added"
        );
    }

    function test_CanClaimFees_FlethAdded(uint256 _nativeTokenAdded) public {
        // Provide sufficient nativeToken to fund it
        deal(address(WETH), address(positionManager), _nativeTokenAdded);

        // Set the {PositionManager} fees for {MemecoinTreasury} to a positive amount
        vm.assume(_nativeTokenAdded > 0);
        positionManager.allocateFeesMock({
            _poolId: PoolId.wrap(bytes32("1")),
            _recipient: payable(address(memecoinTreasury)),
            _amount: _nativeTokenAdded
        });

        // Record initial balance
        uint256 initialBalance = WETH.balanceOf(address(memecoinTreasury));

        // Call claimFees
        memecoinTreasury.claimFees();

        // Check that ETH balance increased by the expected amount
        assertEq(
            WETH.balanceOf(address(memecoinTreasury)),
            initialBalance + _nativeTokenAdded,
            "nativeToken should have been added"
        );
    }

    function test_CanClaimFeesDuringTransaction(uint256 _nativeTokenAdded) public {
        // Provide sufficient native token to the {PositionManager}
        deal(address(WETH), address(positionManager), _nativeTokenAdded);

        // Set the {PositionManager} fees for {MemecoinTreasury} to a positive amount
        vm.assume(_nativeTokenAdded > 0);
        positionManager.allocateFeesMock({
            _poolId: PoolId.wrap(bytes32("1")),
            _recipient: payable(address(memecoinTreasury)),
            _amount: _nativeTokenAdded
        });

        // Record initial balance
        uint256 initialBalance = WETH.balanceOf(address(memecoinTreasury));

        // Approve our blank action and execute it, which should claim the fees
        actionManager.approveAction(address(blankAction));
        memecoinTreasury.executeAction(address(blankAction), "");

        // Check that ETH balance increased by the expected amount
        assertEq(
            WETH.balanceOf(address(memecoinTreasury)),
            initialBalance + _nativeTokenAdded,
            "nativeToken should have been added"
        );
    }

}
