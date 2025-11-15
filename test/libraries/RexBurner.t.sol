// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {RexBurner} from "@rexpump/libraries/RexBurner.sol";

import {RexPumpTest} from "../RexPumpTest.sol";


contract RexBurnerTest is RexPumpTest {

    address owner;
    address user;

    address payable burnerAddress;

    function setUp() public {
        _deployPlatform();

        owner = address(this);
        user = address(0x123);

        burnerAddress = payable(address(0x456));

        // Make sure contract starts with no burner set
        assertEq(rexBurner.burner(), address(0));
    }

    function test_Constructor() public view {
        assertEq(address(rexBurner.nativeToken()), address(nativeToken));
    }

    function test_CanSetBurner(address payable _burner) public {
        vm.expectEmit(true, true, false, false);
        emit RexBurner.BurnerUpdated(_burner);

        rexBurner.setBurner(_burner);
        assertEq(rexBurner.burner(), _burner);
    }

    function test_CanBuyAndBurnIfNoBurnerSet(uint256 _amount) public {
        vm.startPrank(user);

        // Deposit some ETH -> nativeToken to the user
        deal(user, _amount);
        nativeToken.deposit{value: _amount}();

        // User approves transfer
        nativeToken.approve(address(rexBurner), _amount);

        // Send tokens while no burner is set
        rexBurner.buyAndBurn(_amount);

        // Contract should hold the tokens
        assertEq(nativeToken.balanceOf(address(rexBurner)), _amount);
        assertEq(nativeToken.balanceOf(user), 0);
        vm.stopPrank();
    }

    function test_CanBuyAndBurn(uint256 _amount, uint256 _sendAmount) public {
        vm.assume(_sendAmount < _amount);

        vm.startPrank(user);

        // Deposit some ETH -> nativeToken to the user
        deal(user, _amount);
        nativeToken.deposit{value: _amount}();

        nativeToken.approve(address(rexBurner), _amount);

        // Set burner
        vm.stopPrank();
        rexBurner.setBurner(burnerAddress);

        // User sends tokens
        vm.startPrank(user);
        rexBurner.buyAndBurn(_sendAmount);
        vm.stopPrank();

        // Tokens should go to the burner
        assertEq(nativeToken.balanceOf(burnerAddress), _sendAmount);
        assertEq(nativeToken.balanceOf(address(rexBurner)), 0);
        assertEq(nativeToken.balanceOf(user), _amount - _sendAmount);
    }

    function test_CanBuyAndBurnBalanceOfSelf(uint256 _amount) public {
        vm.startPrank(user);

        // Deposit some ETH -> nativeToken to the user
        deal(user, _amount);
        nativeToken.deposit{value: _amount}();

        nativeToken.approve(address(rexBurner), _amount);

        // Set burner
        vm.stopPrank();
        rexBurner.setBurner(burnerAddress);

        // User executes buyAndBurnBalanceOfSelf
        vm.startPrank(user);
        rexBurner.buyAndBurnBalanceOfSelf();
        vm.stopPrank();

        assertEq(nativeToken.balanceOf(burnerAddress), _amount);
        assertEq(nativeToken.balanceOf(address(rexBurner)), 0);
        assertEq(nativeToken.balanceOf(user), 0);
    }

    function test_CanSendEthAndIsConvertedToFleth(uint64 _amount) public {
        vm.assume(_amount != 0);

        deal(user, _amount);

        (bool sent,) = payable(address(rexBurner)).call{value: _amount}("");
        assertTrue(sent);

        assertEq(payable(address(rexBurner)).balance, 0);
        assertEq(nativeToken.balanceOf(address(rexBurner)), _amount);
    }
}
