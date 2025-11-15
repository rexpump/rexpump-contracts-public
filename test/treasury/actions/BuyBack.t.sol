// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";

import {BuyBackAction, ITreasuryAction} from "@rexpump/treasury/actions/BuyBack.sol";
import {MemecoinTreasury} from "@rexpump/treasury/MemecoinTreasury.sol";
import {PositionManager} from "@rexpump/PositionManager.sol";

import {IMemecoin} from "@rexpump-interfaces/IMemecoin.sol";

import {RexPumpTest} from "../../RexPumpTest.sol";


contract BuyBackActionTest is RexPumpTest {

    PoolKey poolKey;
    BuyBackAction action;
    MemecoinTreasury memecoinTreasury;

    address memecoin;

    function setUp() public {
        _deployPlatform();

        // RexPump a new token
        memecoin = positionManager.rexpump(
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

        // Get our Treasury contract
        memecoinTreasury = MemecoinTreasury(IMemecoin(memecoin).treasury());

        poolKey = positionManager.poolKey(memecoin);

        // Deploy our action
        action = new BuyBackAction(positionManager.nativeToken(), address(poolSwap));

        // Approve our action in the ActionManager
        positionManager.actionManager().approveAction(address(action));
    }

    function test_CanGetConstructorVariables() public view {
        assertEq(Currency.unwrap(action.nativeToken()), positionManager.nativeToken());
        assertEq(address(action.poolSwap()), address(poolSwap));
    }

    function test_CanBuyBackWithZeroNativeTokens() public {
        // If the user has zero balance, then the event will return without reverting, but
        // it won't emit any events.
        memecoinTreasury.executeAction(address(action), abi.encode(TickMath.MIN_SQRT_PRICE));
    }

    function test_CanBuyBack() public {
        uint256 _amount = 1 ether;

        _bypassFairLaunch();

        // Add token liquidity
        _addLiquidityToPool(memecoin, 100 ether, false);

        // Deal and approve
        deal(Currency.unwrap(poolKey.currency0), address(memecoinTreasury), _amount);

        vm.expectEmit();
        emit ITreasuryAction.ActionExecuted(poolKey, -1000000000000000000, 1974064050842613584);

        memecoinTreasury.executeAction(address(action), abi.encode(TickMath.MIN_SQRT_PRICE + 1));
    }

}
