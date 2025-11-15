// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolManager} from "@uniswap/v4-core/src/PoolManager.sol";
import {PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {IHooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";

import {BuyBackAndBurnRex} from "@rexpump/subscribers/BuyBackAndBurnRex.sol";
import {PositionManager} from "@rexpump/PositionManager.sol";

import {MemecoinMock} from "test/mocks/MemecoinMock.sol";

import {RexPumpTest} from "../RexPumpTest.sol";


contract BuyBackAndBurnRexTest is RexPumpTest {

    using PoolIdLibrary for PoolKey;
    using StateLibrary for PoolManager;

    PoolKey poolKey;

    address alice = makeAddr("alice");
    address memecoinTreasury;

    MemecoinMock memecoin;

    constructor () {
        // Deploy our platform
        _deployPlatform();

        // Create our memecoin
        address _memecoin = positionManager.rexpump(PositionManager.RexPumpParams("name", "symbol", "https://token.gg/", supplyShare(50), 30 minutes, 0, address(this), 50_00, 0, abi.encode(""), abi.encode(1_000)));
        memecoin = MemecoinMock(_memecoin);

        uint256 tokenId = rexpump.tokenId(_memecoin);

        // Register the treasury
        memecoinTreasury = rexpump.memecoinTreasury(tokenId);
    }

    function setUp() public {
        poolKey = PoolKey({
            currency0: Currency.wrap(address(nativeToken)),
            currency1: Currency.wrap(address(memecoin)),
            fee: 0,
            tickSpacing: TICK_SPACING,
            hooks: IHooks(address(positionManager))
        });

        // Attach our Notifier subscriber
        positionManager.notifier().subscribe(address(buyBackAndBurnRex), "");
        buyBackAndBurnRex.setPoolKey(poolKey);
    }

    function test_Can_ReceiveEthAndConvertToFleth() public {
        (bool success,) = address(buyBackAndBurnRex).call{value: 1 ether}("");
        assertTrue(success);

        assertEq(payable(address(buyBackAndBurnRex)).balance, 0);
        assertEq(nativeToken.balanceOf(address(buyBackAndBurnRex)), 1 ether);
    }

    function test_Can_InitializePositionWithSwap() public poolHasLiquidity {
        // Confirm that the position is not currently initialized
        (bool isInitialized,,,,) = buyBackAndBurnRex.positionInfo();
        assertFalse(isInitialized);

        // Transfer enough ETH to the subscriber that the position will trigger
        address(buyBackAndBurnRex).call{value: 1 ether}("");

        // Make an arbritrary swap that will trigger the buy
        deal(address(nativeToken), address(this), 1 ether);
        nativeToken.approve(address(poolSwap), type(uint256).max);
        _swap(
            IPoolManager.SwapParams({
                zeroForOne: true,
                amountSpecified: -1 ether,
                sqrtPriceLimitX96: TickMath.MIN_SQRT_PRICE + 1
            })
        );

        // It should initialize the position, just below the current price
        (bool initialized, int24 tickLower, int24 tickUpper, uint256 spent, uint256 burned) = buyBackAndBurnRex.positionInfo();
        assertTrue(initialized);
        assertEq(spent, 1 ether);
        assertEq(burned, 0);

        (uint128 liquidity,,) = poolManager.getPositionInfo({
            poolId: poolKey.toId(),
            owner: address(buyBackAndBurnRex),
            tickLower: tickLower,
            tickUpper: tickUpper,
            salt: ""
        });

        // Position should now have sufficient liquidity
        assertGt(liquidity, 0);

        // Transfer ETH to the subscriber that will trigger again
        address(buyBackAndBurnRex).call{value: 1.5 ether}("");

        // Make an arbritrary swap that will trigger the buy
        deal(address(nativeToken), address(this), 10 ether);
        nativeToken.approve(address(poolSwap), type(uint256).max);
        _swap(
            IPoolManager.SwapParams({
                zeroForOne: true,
                amountSpecified: -10 ether,
                sqrtPriceLimitX96: TickMath.MIN_SQRT_PRICE + 1
            })
        );

        // It should initialize the position, just below the current price
        (initialized,,, spent, burned) = buyBackAndBurnRex.positionInfo();
        assertTrue(initialized);
        assertEq(spent, 2.5 ether);
        assertEq(burned, 0);
    }

    function test_Can_SetEthThreshold(uint256 _threshold) public {
        vm.expectEmit();
        emit BuyBackAndBurnRex.ThresholdUpdated(_threshold);

        buyBackAndBurnRex.setEthThreshold(_threshold);

        assertEq(buyBackAndBurnRex.ethThreshold(), _threshold);
    }

    function test_Cannot_SetEthThreshold_IfNotOwner(address _caller, uint256 _threshold) public {
        vm.assume(_caller != address(this));

        vm.startPrank(_caller);

        vm.expectRevert(UNAUTHORIZED);
        buyBackAndBurnRex.setEthThreshold(_threshold);

        vm.stopPrank();
    }

    function test_Can_SetPoolKey() public {
        vm.expectEmit();
        emit BuyBackAndBurnRex.PoolKeyUpdated(poolKey);

        buyBackAndBurnRex.setPoolKey(poolKey);
    }

    function test_Cannot_SetPoolKey_IfNotOwner(address _caller) public {
        vm.assume(_caller != address(this));

        vm.startPrank(_caller);

        vm.expectRevert(UNAUTHORIZED);
        buyBackAndBurnRex.setPoolKey(poolKey);

        vm.stopPrank();
    }

    // Helpers

    function _swap(IPoolManager.SwapParams memory swapParams) internal returns (BalanceDelta delta) {
        delta = poolSwap.swap(
            poolKey,
            swapParams
        );
    }

    modifier poolHasLiquidity() {
        // Ensure that FairLaunch period has ended for the token
        vm.warp(block.timestamp + 1 days);

        memecoin.mint(alice, 100_000_000 ether);
        deal(address(nativeToken), alice, 100_000_000 ether);

        vm.startPrank(alice);
        memecoin.approve(address(poolModifyPosition), type(uint256).max);
        nativeToken.approve(address(poolModifyPosition), type(uint256).max);

        poolModifyPosition.modifyLiquidity(
            poolKey,
            IPoolManager.ModifyLiquidityParams({
                tickLower: TickMath.minUsableTick(TICK_SPACING),
                tickUpper: TickMath.maxUsableTick(TICK_SPACING),
                liquidityDelta: 1000 ether,
                salt: ""
            }),
            ""
        );
        vm.stopPrank();

        deal(address(nativeToken), alice, 0);

        _;
    }

}
