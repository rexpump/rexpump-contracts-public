// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolIdLibrary, PoolId} from "@uniswap/v4-core/src/types/PoolId.sol";

import {FeeEscrow} from "@rexpump/escrows/FeeEscrow.sol";
import {PositionManager} from "@rexpump/PositionManager.sol";
import {ProtocolFeeRecipient} from "@rexpump/ProtocolFeeRecipient.sol";

import {RexPumpTest} from "./RexPumpTest.sol";


contract ProtocolFeeRecipientTest is RexPumpTest {

    using PoolIdLibrary for PoolKey;

    ProtocolFeeRecipient protocolFeeRecipient;

    constructor () {
        _deployPlatform();

        // Deploy our {ProtocolFeeRecipient}
        protocolFeeRecipient = new ProtocolFeeRecipient();

        // Deposit some nativeToken that we can use during tests so that we can unwrap it
        deal(address(this), type(uint128).max);
        nativeToken.deposit{value: type(uint128).max}(0);
    }

    function test_CanGetAvailable(uint64 _eth, uint64 _pm1, uint64 _pm2) public {
        deal(address(protocolFeeRecipient), _eth);

        FeeEscrow feeEscrow1 = new FeeEscrow(address(nativeToken), address(indexer));
        FeeEscrow feeEscrow2 = new FeeEscrow(address(nativeToken), address(indexer));

        // Approve fees to be transferred to the escrows
        nativeToken.approve(address(feeEscrow1), type(uint256).max);
        nativeToken.approve(address(feeEscrow2), type(uint256).max);

        protocolFeeRecipient.setFeeEscrow(address(feeEscrow1), true);
        protocolFeeRecipient.setFeeEscrow(address(feeEscrow2), true);

        PoolId poolId = _rexpumpToken();

        if (_pm1 != 0) {
            nativeToken.transfer(address(feeEscrow1), _pm1);
            feeEscrow1.allocateFees(poolId, address(protocolFeeRecipient), _pm1);
        }

        if (_pm2 != 0) {
            nativeToken.transfer(address(feeEscrow2), _pm2);
            feeEscrow2.allocateFees(poolId, address(protocolFeeRecipient), _pm2);
        }

        // We should be able to see the total amount available
        assertEq(protocolFeeRecipient.available(), uint256(_eth) + _pm1 + _pm2);

        // We should only hold the ETH value, and not have claimed any fees
        assertEq(payable(address(protocolFeeRecipient)).balance, uint256(_eth));
    }

    function test_CanClaim(uint64 _eth, uint64 _pm1, uint64 _pm2) public {
        // Set a recipient and ensure they start with zero ETH
        address payable _recipient = payable(address(420));
        deal(_recipient, 0);

        deal(address(protocolFeeRecipient), _eth);

        FeeEscrow feeEscrow1 = new FeeEscrow(address(nativeToken), address(indexer));
        FeeEscrow feeEscrow2 = new FeeEscrow(address(nativeToken), address(indexer));

        // Approve fees to be transferred to the escrows
        nativeToken.approve(address(feeEscrow1), type(uint256).max);
        nativeToken.approve(address(feeEscrow2), type(uint256).max);

        protocolFeeRecipient.setFeeEscrow(address(feeEscrow1), true);
        protocolFeeRecipient.setFeeEscrow(address(feeEscrow2), true);

        PoolId poolId = _rexpumpToken();

        if (_pm1 != 0) {
            nativeToken.transfer(address(feeEscrow1), _pm1);
            feeEscrow1.allocateFees(poolId, address(protocolFeeRecipient), _pm1);
        }

        if (_pm2 != 0) {
            nativeToken.transfer(address(feeEscrow2), _pm2);
            feeEscrow2.allocateFees(poolId, address(protocolFeeRecipient), _pm2);
        }

        // We should be able to see the total amount available
        uint256 available = protocolFeeRecipient.available();

        // Make our claim
        uint256 sentAmount = protocolFeeRecipient.claim(_recipient);

        // Confirm that we have claimed the correct amount
        assertEq(sentAmount, available, "sentAmount != available");
        assertEq(sentAmount, uint256(_eth) + _pm1 + _pm2, "sentAmount != sum of fuzz");

        // Confirm that our recipient received the full amount of eth
        assertEq(payable(address(_recipient)).balance, sentAmount, "Incorrect recipient ETH received");
    }

    function test_CanAddFeeEscrow() public {
        FeeEscrow feeEscrow = new FeeEscrow(address(nativeToken), address(indexer));

        vm.expectEmit();
        emit ProtocolFeeRecipient.FeeEscrowUpdated(address(feeEscrow), true);

        protocolFeeRecipient.setFeeEscrow(address(feeEscrow), true);
    }

    function test_CanRemoveFeeEscrow() public {
        FeeEscrow feeEscrow = new FeeEscrow(address(nativeToken), address(indexer));

        protocolFeeRecipient.setFeeEscrow(address(feeEscrow), true);

        vm.expectEmit();
        emit ProtocolFeeRecipient.FeeEscrowUpdated(address(feeEscrow), false);

        protocolFeeRecipient.setFeeEscrow(address(feeEscrow), false);
    }

    function _rexpumpToken() internal returns (PoolId poolId_) {
        address memecoin = positionManager.rexpump(PositionManager.RexPumpParams("name", "symbol", "https://token.gg/", 0, 0, 0, address(this), 0, 0, abi.encode(""), abi.encode(1_000)));
        return positionManager.poolKey(memecoin).toId();
    }

}
