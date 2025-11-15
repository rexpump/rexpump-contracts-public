// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {PositionManager} from "@rexpump/PositionManager.sol";
import {PreventNoFairLaunch} from "@rexpump/subscribers/PreventNoFairLaunch.sol";

import {RexPumpTest} from "../RexPumpTest.sol";


contract PreventNoFairLaunchTest is RexPumpTest {

    PreventNoFairLaunch internal preventNoFairLaunch;

    constructor () {
        // Deploy our platform
        _deployPlatform();
    }

    /**
     * Ensures that a valid value can still rexpump.
     */
    function test_CanRexPumpValidInitialTokenFairLaunch(
        uint256 _initialTokenFairLaunch,
        uint256 _premineAmount,
        bool _flipped
    ) public flipTokens(_flipped) {
        _registerSubscriber();

        _initialTokenFairLaunch = bound(
            _initialTokenFairLaunch,
            preventNoFairLaunch.MINIMUM_INITIAL_TOKENS(),
            69e27
        );

        vm.assume(_premineAmount <= _initialTokenFairLaunch);

        positionManager.rexpump(
            PositionManager.RexPumpParams({
                name: "Token Name",
                symbol: "TOKEN",
                tokenUri: "https://rexpump.gg/",
                initialTokenFairLaunch: _initialTokenFairLaunch,
                fairLaunchDuration: 30 minutes,
                premineAmount: _premineAmount,
                creator: address(this),
                creatorFeeAllocation: 20_00,
                rexpumpAt: 0,
                initialPriceParams: abi.encode(""),
                feeCalculatorParams: abi.encode(1_000)
            })
        );
    }

    /**
     * Ensures that an invalid value cannot rexpump.
     */
    function test_CannotRexPumpNoInitialTokenFairLaunch(
        uint256 _initialTokenFairLaunch,
        bool _flipped
    ) public flipTokens(_flipped) {
        _registerSubscriber();

        vm.assume(_initialTokenFairLaunch < preventNoFairLaunch.MINIMUM_INITIAL_TOKENS());

        vm.expectRevert();
        positionManager.rexpump(
            PositionManager.RexPumpParams({
                name: "Token Name",
                symbol: "TOKEN",
                tokenUri: "https://rexpump.gg/",
                initialTokenFairLaunch: _initialTokenFairLaunch,
                fairLaunchDuration: 30 minutes,
                premineAmount: 0,
                creator: address(this),
                creatorFeeAllocation: 20_00,
                rexpumpAt: 0,
                initialPriceParams: abi.encode(""),
                feeCalculatorParams: abi.encode(1_000)
            })
        );
    }

    /**
     * Attach our Notifier subscriber.
     *
     * @dev This is done as a function call as our `flipTokens` modifier would unset this
     * when set once in the constructor.
     */
    function _registerSubscriber() internal {
        preventNoFairLaunch = new PreventNoFairLaunch(address(positionManager.notifier()));
        positionManager.notifier().subscribe(address(preventNoFairLaunch), "");
    }

}
