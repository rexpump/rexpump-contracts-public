// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {toBeforeSwapDelta} from "@uniswap/v4-core/src/types/BeforeSwapDelta.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {IHooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";

import {AnyRexPump} from "@rexpump/AnyRexPump.sol";
import {AnyPositionManager} from "@rexpump/AnyPositionManager.sol";
import {BidWall} from "@rexpump/bidwall/BidWall.sol";

import {ERC20Mock} from "test/tokens/ERC20Mock.sol";

import {RexPumpTest} from "./RexPumpTest.sol";


contract AnyPositionManagerTest is RexPumpTest {

    using PoolIdLibrary for PoolKey;

    address internal memecoin;

    constructor () {
        // Deploy our platform
        _deployPlatform();

        // deploy & mint ERC20Mock for tests
        memecoin = address(new ERC20Mock(address(this)));
        ERC20Mock(memecoin).mint(address(this), 100_000 ether);
    }

    function test_approveMemecoin_RevertsIfNotOwner(address _caller) public {
        vm.assume(_caller != anyPositionManager.owner());

        vm.expectRevert(UNAUTHORIZED);
        vm.prank(_caller);
        anyPositionManager.approveCreator(address(this), true);
    }

    function test_approveCreator_SuccessIfOwner(address _creator, bool _isApproved) public {
        anyPositionManager.approveCreator(_creator, _isApproved);
        assertEq(anyPositionManager.approvedMemecoinCreator(_creator), _isApproved);
    }

    function test_CannotRexPumpIfNotApproved() public {
        vm.expectRevert(AnyPositionManager.CallerIsNotApprovedCreator.selector);
        anyPositionManager.rexpump(
            AnyPositionManager.RexPumpParams({
                memecoin: memecoin,
                creator: address(this),
                creatorFeeAllocation: 50_00,
                initialPriceParams: abi.encode(""),
                feeCalculatorParams: abi.encode(1_000)
            })
        );
    }

    function test_CanRexPump(uint24 _creatorFeeAllocation, bool _flipped) public flipTokens(_flipped) {
        vm.assume(_creatorFeeAllocation <= 100_00);
        _approveCreator(address(this));

        anyPositionManager.rexpump(
            AnyPositionManager.RexPumpParams({
                memecoin: memecoin,
                creator: address(this),
                creatorFeeAllocation: _creatorFeeAllocation,
                initialPriceParams: abi.encode(""),
                feeCalculatorParams: abi.encode(1_000)
            })
        );

        PoolKey memory poolKey = anyPositionManager.poolKey(memecoin);
        uint256 tokenId = anyRexPump.tokenId(memecoin);

        assertEq(Currency.unwrap(poolKey.currency0), _flipped ? memecoin : address(WETH));
        assertEq(Currency.unwrap(poolKey.currency1), _flipped ? address(WETH) : memecoin);
        assertEq(poolKey.fee, 0);
        assertEq(poolKey.tickSpacing, 60);
        assertEq(address(poolKey.hooks), address(anyPositionManager));

        assertEq(anyRexPump.ownerOf(tokenId), address(this));
        assertEq(anyRexPump.memecoin(tokenId), memecoin);
        assertEq(anyRexPump.tokenURI(tokenId), "https://api.rexpump.gg/token/1");
    }

    function test_CanMassRexPump(uint8 rexpumpCount, bool _flipped) public flipTokens(_flipped) {
        for (uint256 i; i < rexpumpCount; ++i) {
            memecoin = address(new ERC20Mock(address(this)));
            _approveCreator(address(this));

            anyPositionManager.rexpump(
                AnyPositionManager.RexPumpParams({
                    memecoin: memecoin,
                    creator: address(this),
                    creatorFeeAllocation: 50_00,
                    initialPriceParams: abi.encode(""),
                    feeCalculatorParams: abi.encode(1_000)
                })
            );
        }
    }

    // Test that only the owner can call setInitialPrice
    function test_CanOnlySetInitialPriceAsOwner() public {
        // Call as non-owner, should revert
        vm.startPrank(address(1));
        vm.expectRevert(UNAUTHORIZED);
        anyPositionManager.setInitialPrice(address(initialPrice));
        vm.stopPrank();

        // Call as owner, should succeed
        anyPositionManager.setInitialPrice(address(initialPrice));
    }

    // Test setting a valid InitialPrice contract
    function test_CanSetValidInitialPrice() public {
        // Set valid InitialPrice contract
        anyPositionManager.setInitialPrice(address(initialPrice));

        // Ensure the contract state was updated correctly
        assertEq(
            address(anyPositionManager.getInitialPrice()),
            address(initialPrice),
            "Initial price contract should be set correctly"
        );
    }

    // Test that InitialPriceUpdated event is emitted when the initial price is set
    function test_CanGetInitialPriceUpdatedEvent() public {
        // Expect the InitialPriceUpdated event
        vm.expectEmit();
        emit AnyPositionManager.InitialPriceUpdated(address(initialPrice));

        // Call as owner to set valid InitialPrice and emit event
        anyPositionManager.setInitialPrice(address(initialPrice));
    }

    function test_CanCaptureDelta() public {
        int256 amount0;
        int256 amount1;

        address TOKEN = address(1);

        PoolKey memory poolKey = PoolKey({
            currency0: Currency.wrap(address(WETH)),
            currency1: Currency.wrap(TOKEN),
            fee: 0,
            tickSpacing: 60,
            hooks: IHooks(address(anyPositionManager))
        });

        PoolKey memory flippedPoolKey = PoolKey({
            currency0: Currency.wrap(TOKEN),
            currency1: Currency.wrap(address(WETH)),
            fee: 0,
            tickSpacing: 60,
            hooks: IHooks(address(anyPositionManager))
        });

        // This is ETH -> TOKEN on an unflipped pool
        // ETH is specified, TOKEN is unspecified
        (amount0, amount1) = anyPositionManager.captureDelta(
            poolKey,
            IPoolManager.SwapParams({
                zeroForOne: true,
                amountSpecified: -1 ether,
                sqrtPriceLimitX96: TickMath.MIN_SQRT_PRICE + 1
            }),
            toBeforeSwapDelta(-1 ether, 1 ether)
        );

        assertEq(amount0, 1 ether);
        assertEq(amount1, -1 ether);

        (amount0, amount1) = anyPositionManager.captureDeltaSwapFee(
            poolKey,
            IPoolManager.SwapParams({
                zeroForOne: true,
                amountSpecified: -1 ether,
                sqrtPriceLimitX96: TickMath.MIN_SQRT_PRICE + 1
            }),
            1 ether
        );

        assertEq(amount0, 0);
        assertEq(amount1, -1 ether);

        // This is ETH -> TOKEN on an unflipped pool
        // TOKEN is specified, ETH is unspecified
        (amount0, amount1) = anyPositionManager.captureDelta(
            poolKey,
            IPoolManager.SwapParams({
                zeroForOne: true,
                amountSpecified: 1 ether,
                sqrtPriceLimitX96: TickMath.MIN_SQRT_PRICE + 1
            }),
            toBeforeSwapDelta(1 ether, -1 ether)
        );

        assertEq(amount0, 1 ether);
        assertEq(amount1, -1 ether);

        (amount0, amount1) = anyPositionManager.captureDeltaSwapFee(
            poolKey,
            IPoolManager.SwapParams({
                zeroForOne: true,
                amountSpecified: 1 ether,
                sqrtPriceLimitX96: TickMath.MIN_SQRT_PRICE + 1
            }),
            1 ether
        );

        assertEq(amount0, -1 ether);
        assertEq(amount1, 0);

        // This is TOKEN -> ETH on an unflipped pool
        // TOKEN is specified, ETH is unspecified
        (amount0, amount1) = anyPositionManager.captureDelta(
            poolKey,
            IPoolManager.SwapParams({
                zeroForOne: false,
                amountSpecified: -1 ether,
                sqrtPriceLimitX96: TickMath.MAX_SQRT_PRICE - 1
            }),
            toBeforeSwapDelta(1 ether, -1 ether)
        );

        assertEq(amount0, 1 ether);
        assertEq(amount1, -1 ether);

        (amount0, amount1) = anyPositionManager.captureDeltaSwapFee(
            poolKey,
            IPoolManager.SwapParams({
                zeroForOne: false,
                amountSpecified: -1 ether,
                sqrtPriceLimitX96: TickMath.MAX_SQRT_PRICE - 1
            }),
            1 ether
        );

        assertEq(amount0, -1 ether);
        assertEq(amount1, 0);

        // This is TOKEN -> ETH on an unflipped pool
        // ETH is specified, TOKEN is unspecified
        (amount0, amount1) = anyPositionManager.captureDelta(
            poolKey,
            IPoolManager.SwapParams({
                zeroForOne: false,
                amountSpecified: 1 ether,
                sqrtPriceLimitX96: TickMath.MAX_SQRT_PRICE - 1
            }),
            toBeforeSwapDelta(-1 ether, 1 ether)
        );

        assertEq(amount0, 1 ether);
        assertEq(amount1, -1 ether);

        (amount0, amount1) = anyPositionManager.captureDeltaSwapFee(
            poolKey,
            IPoolManager.SwapParams({
                zeroForOne: false,
                amountSpecified: 1 ether,
                sqrtPriceLimitX96: TickMath.MAX_SQRT_PRICE - 1
            }),
            1 ether
        );

        assertEq(amount0, 0);
        assertEq(amount1, -1 ether);

        // This is ETH -> TOKEN on an flipped pool
        // ETH is specified, TOKEN is unspecified
        (amount0, amount1) = anyPositionManager.captureDelta(
            flippedPoolKey,
            IPoolManager.SwapParams({
                zeroForOne: false,
                amountSpecified: -1 ether,
                sqrtPriceLimitX96: TickMath.MAX_SQRT_PRICE - 1
            }),
            toBeforeSwapDelta(-1 ether, 1 ether)
        );

        assertEq(amount0, -1 ether);
        assertEq(amount1, 1 ether);

        (amount0, amount1) = anyPositionManager.captureDeltaSwapFee(
            flippedPoolKey,
            IPoolManager.SwapParams({
                zeroForOne: false,
                amountSpecified: -1 ether,
                sqrtPriceLimitX96: TickMath.MAX_SQRT_PRICE - 1
            }),
            1 ether
        );

        assertEq(amount0, -1 ether);
        assertEq(amount1, 0);

        // This is ETH -> TOKEN on an flipped pool
        // TOKEN is specified, ETH is unspecified
        (amount0, amount1) = anyPositionManager.captureDelta(
            flippedPoolKey,
            IPoolManager.SwapParams({
                zeroForOne: false,
                amountSpecified: 1 ether,
                sqrtPriceLimitX96: TickMath.MAX_SQRT_PRICE - 1
            }),
            toBeforeSwapDelta(1 ether, -1 ether)
        );

        assertEq(amount0, -1 ether);
        assertEq(amount1, 1 ether);

        // This is TOKEN -> ETH on an flipped pool
        // TOKEN is specified, ETH is unspecified
        (amount0, amount1) = anyPositionManager.captureDelta(
            flippedPoolKey,
            IPoolManager.SwapParams({
                zeroForOne: true,
                amountSpecified: -1 ether,
                sqrtPriceLimitX96: TickMath.MIN_SQRT_PRICE + 1
            }),
            toBeforeSwapDelta(1 ether, -1 ether)
        );

        assertEq(amount0, -1 ether);
        assertEq(amount1, 1 ether);

        // This is TOKEN -> ETH on an flipped pool
        // ETH is specified, TOKEN is unspecified
        (amount0, amount1) = anyPositionManager.captureDelta(
            flippedPoolKey,
            IPoolManager.SwapParams({
                zeroForOne: true,
                amountSpecified: 1 ether,
                sqrtPriceLimitX96: TickMath.MIN_SQRT_PRICE + 1
            }),
            toBeforeSwapDelta(-1 ether, 1 ether)
        );

        assertEq(amount0, -1 ether);
        assertEq(amount1, 1 ether);
    }

    function test_CanBurn721IfCreator() public {
        _approveCreator(address(this));

        anyPositionManager.rexpump(
            AnyPositionManager.RexPumpParams({
                memecoin: memecoin,
                creator: address(this),
                creatorFeeAllocation: 50_00,
                initialPriceParams: abi.encode(""),
                feeCalculatorParams: abi.encode(1_000)
            })
        );

        uint256 tokenId = anyRexPump.tokenId(memecoin);

        anyRexPump.burn(tokenId);

        // Confirm our expected ERC721 responses. The owner should revert as is expected, but
        // our creator call should handle this and instead just return a zero address.
        vm.expectRevert();
        anyRexPump.ownerOf(tokenId);

        assertEq(anyRexPump.creator(memecoin), address(0));
    }

    function test_CanBurn721IfApproved() public {
        _approveCreator(address(this));

        anyPositionManager.rexpump(
            AnyPositionManager.RexPumpParams({
                memecoin: memecoin,
                creator: address(this),
                creatorFeeAllocation: 50_00,
                initialPriceParams: abi.encode(""),
                feeCalculatorParams: abi.encode(1_000)
            })
        );

        uint256 tokenId = anyRexPump.tokenId(memecoin);

        address approvedCaller = address(1);
        anyRexPump.approve(approvedCaller, tokenId);

        vm.prank(approvedCaller);
        anyRexPump.burn(tokenId);
    }

    function test_CannotBurn721IfNotCreatorOrApproved() public {
        _approveCreator(address(this));

        anyPositionManager.rexpump(
            AnyPositionManager.RexPumpParams({
                memecoin: memecoin,
                creator: address(this),
                creatorFeeAllocation: 50_00,
                initialPriceParams: abi.encode(""),
                feeCalculatorParams: abi.encode(1_000)
            })
        );

        uint256 tokenId = anyRexPump.tokenId(memecoin);

        address unapprovedCaller = address(1);
        vm.prank(unapprovedCaller);
        vm.expectRevert(bytes4(0x4b6e7f18)); // NotOwnerNorApproved()
        anyRexPump.burn(tokenId);
    }

    function test_CannotRexPumpWithInvalidCreatorFeeAllocation(uint24 _creatorFeeAllocation) public {
        vm.assume(_creatorFeeAllocation > 100_00);
        _approveCreator(address(this));

        vm.expectRevert(abi.encodeWithSelector(AnyRexPump.CreatorFeeAllocationInvalid.selector, _creatorFeeAllocation, anyRexPump.MAX_CREATOR_ALLOCATION()));
        anyPositionManager.rexpump(
            AnyPositionManager.RexPumpParams({
                memecoin: memecoin,
                creator: address(this),
                creatorFeeAllocation: _creatorFeeAllocation,
                initialPriceParams: abi.encode(""),
                feeCalculatorParams: abi.encode(1_000)
            })
        );
    }

    function test_CanSwap(uint256 _seed) public {
        _rexpump();

        // Ensure we have enough tokens for liquidity and approve them for our {PoolManager}
        deal(address(anyPositionManager.nativeToken()), address(this), 10e27);
        IERC20(anyPositionManager.nativeToken()).approve(address(poolModifyPosition), type(uint256).max);
        IERC20(memecoin).approve(address(poolModifyPosition), type(uint256).max);

        PoolKey memory poolKey = anyPositionManager.poolKey(memecoin);

        // Modify our position with additional ETH and tokens
        poolModifyPosition.modifyLiquidity(
            poolKey,
            IPoolManager.ModifyLiquidityParams({
                tickLower: TickMath.minUsableTick(poolKey.tickSpacing),
                tickUpper: TickMath.maxUsableTick(poolKey.tickSpacing),
                liquidityDelta: 10 ether,
                salt: ""
            }),
            ""
        );

        IERC20(anyPositionManager.nativeToken()).approve(address(poolSwap), type(uint256).max);
        IERC20(memecoin).approve(address(poolSwap), type(uint256).max);

        for (uint256 i = 0; i < 32; i++) {
            // Generate a pseudo-random number using keccak256 with the seed and index. We wrap the value
            // into an int48 to protect us from hitting values outside the cast.
            int256 swapValue = int256(int48(int256(uint256(keccak256(abi.encodePacked(_seed, i))))));

            // Determine the boolean value based on the least significant bit of the hash
            bool zeroForOne = (uint256(keccak256(abi.encodePacked(_seed, i))) & 1) == 1;
            bool flipSwapValue = (uint256(keccak256(abi.encodePacked(_seed / 2, i))) & 1) == 1;

            poolSwap.swap(
                poolKey,
                IPoolManager.SwapParams({
                    zeroForOne: zeroForOne,
                    amountSpecified: flipSwapValue ? swapValue : -swapValue,
                    sqrtPriceLimitX96: zeroForOne ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1
                })
            );
        }
    }

    function test_CanSwapWithBidWall() public {
        _rexpump();

        // Ensure we have enough tokens for liquidity and approve them for our {PoolManager}
        deal(address(anyPositionManager.nativeToken()), address(this), 10e27);
        IERC20(anyPositionManager.nativeToken()).approve(address(poolModifyPosition), type(uint256).max);
        IERC20(memecoin).approve(address(poolModifyPosition), type(uint256).max);

        PoolKey memory poolKey = anyPositionManager.poolKey(memecoin);

        // Modify our position with additional ETH and tokens
        poolModifyPosition.modifyLiquidity(
            poolKey,
            IPoolManager.ModifyLiquidityParams({
                tickLower: TickMath.minUsableTick(poolKey.tickSpacing),
                tickUpper: TickMath.maxUsableTick(poolKey.tickSpacing),
                liquidityDelta: 10 ether,
                salt: ""
            }),
            ""
        );

        IERC20(anyPositionManager.nativeToken()).approve(address(poolSwap), type(uint256).max);
        IERC20(memecoin).approve(address(poolSwap), type(uint256).max);

        // Make a swap big enough to trigger the BidWall
        poolSwap.swap(
            poolKey,
            IPoolManager.SwapParams({
                zeroForOne: true,
                amountSpecified: -1000 ether,
                sqrtPriceLimitX96: TickMath.MIN_SQRT_PRICE + 1
            })
        );

        // Now make a swap that will hit the BidWall liquidity
        poolSwap.swap(
            poolKey,
            IPoolManager.SwapParams({
                zeroForOne: false,
                amountSpecified: -1 ether,
                sqrtPriceLimitX96: TickMath.MAX_SQRT_PRICE - 1
            })
        );
    }

    function test_CanCloseBidWall() public {
        _rexpump();

        PoolKey memory poolKey = anyPositionManager.poolKey(memecoin);

        anyBidWall.setDisabledState(poolKey, true);
        (bool disabled, , , , , ) = anyBidWall.poolInfo(poolKey.toId());
        assertEq(disabled, true);
    }

    /**
     * The BidWall is repositioned in one of two cases:
     *
     * 1. If the BidWall becomes stale through `checkStalePosition`
     * 2. If `deposit` is called on the BidWall and the amount of pending fees is greater than
     *    the threshold.
     *
     * For the purposes of this test, it is easier to trigger this through `checkStalePosition`.
     */
    function test_CanRepositionBidWall() public {
        _rexpump();

        // Ensure we have enough tokens for liquidity and approve them for our {PoolManager}
        deal(address(anyPositionManager.nativeToken()), address(this), 10e27);
        IERC20(anyPositionManager.nativeToken()).approve(address(poolModifyPosition), type(uint256).max);
        IERC20(memecoin).approve(address(poolModifyPosition), type(uint256).max);

        PoolKey memory poolKey = anyPositionManager.poolKey(memecoin);

        // Modify our position with additional ETH and tokens
        poolModifyPosition.modifyLiquidity(
            poolKey,
            IPoolManager.ModifyLiquidityParams({
                tickLower: TickMath.minUsableTick(poolKey.tickSpacing),
                tickUpper: TickMath.maxUsableTick(poolKey.tickSpacing),
                liquidityDelta: 10 ether,
                salt: ""
            }),
            ""
        );

        IERC20(anyPositionManager.nativeToken()).approve(address(poolSwap), type(uint256).max);
        IERC20(memecoin).approve(address(poolSwap), type(uint256).max);

        // Make a swap big enough to trigger the BidWall
        poolSwap.swap(
            poolKey,
            IPoolManager.SwapParams({
                zeroForOne: true,
                amountSpecified: -1000 ether,
                sqrtPriceLimitX96: TickMath.MIN_SQRT_PRICE + 1
            })
        );

        // Move past our timeout
        vm.warp(block.timestamp + bidWall.staleTimeWindow());

        // We can expect the emit of the `BidWallRepositioned` event to confirm that it has
        // been hit correctly.
        vm.expectEmit();
        emit BidWall.BidWallRepositioned(poolKey.toId(), 4122467602127208476, -44160, -44100);

        // Now make a swap that will hit the BidWall liquidity
        poolSwap.swap(
            poolKey,
            IPoolManager.SwapParams({
                zeroForOne: false,
                amountSpecified: -1 ether,
                sqrtPriceLimitX96: TickMath.MAX_SQRT_PRICE - 1
            })
        );
    }

    function _approveCreator(address _creator) internal {
        anyPositionManager.approveCreator(_creator, true);
    }

    function _rexpump() internal {
        _approveCreator(address(this));

        anyPositionManager.rexpump(
            AnyPositionManager.RexPumpParams({
                memecoin: memecoin,
                creator: address(this),
                creatorFeeAllocation: 50_00,
                initialPriceParams: abi.encode(""),
                feeCalculatorParams: abi.encode(1_000)
            })
        );
    }
}
