// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {Hooks, IHooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolManager} from "@uniswap/v4-core/src/PoolManager.sol";
import {PoolModifyLiquidityTest} from "@uniswap/v4-core/src/test/PoolModifyLiquidityTest.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";

import {RexHooks} from "@rexpump/RexHooks.sol";
import {PoolSwap} from "@rexpump/zaps/PoolSwap.sol";
import {ProtocolRoles} from "@rexpump/libraries/ProtocolRoles.sol";

import {ERC20Mock} from "./tokens/ERC20Mock.sol";
import {RexPumpTest} from "./RexPumpTest.sol";
import {HookMiner} from "./utils/HookMiner.sol";


contract RexHooksTest is RexPumpTest {

    /// Set contract addresses hardcoded on the RexHooks contract
    address public constant TOKEN_0 = 0x000000000D564D5be76f7f0d28fE52605afC7Cf8;
    address public constant TOKEN_1 = 0xF1A7000000950C7ad8Aff13118Bb7aB561A448ee;
    address public constant POOL_MANAGER = 0x498581fF718922c3f8e6A244956aF099B2652b2b;

    /// Our {RexHooks} contract we are testing
    RexHooks internal rexHooks;

    /// Tokens deployed as PoolKey currencies
    ERC20Mock internal token0;
    ERC20Mock internal token1;

    function setUp() public {
        // Deploy our PoolManager to the expected address and update our test contracts
        deployCodeTo("PoolManager.sol", abi.encode(address(this)), POOL_MANAGER);
        poolManager = PoolManager(POOL_MANAGER);
        poolModifyPosition = new PoolModifyLiquidityTest(poolManager);
        poolSwap = new PoolSwap(poolManager);

        // Deploy our ERC20Mock tokens to specific addresses that will be supported on Base
        deployCodeTo("tokens/ERC20Mock.sol:ERC20Mock", abi.encode(address(this)), TOKEN_0);
        deployCodeTo("tokens/ERC20Mock.sol:ERC20Mock", abi.encode(address(this)), TOKEN_1);

        token0 = ERC20Mock(TOKEN_0);
        token1 = ERC20Mock(TOKEN_1);

        // Deploy our RexHooks contract to a valid address
        (, bytes32 salt) = HookMiner.find(
            // @dev The address that will deploy the hook. In `forge test`, this will be the test contract `address(this)`
            // or the pranking address. In `forge script`, this should be `0x4e59b44847b379578588920cA78FbF26c0B4956C`
            // (CREATE2 Deployer Proxy).
            address(this),
            uint160(Hooks.BEFORE_INITIALIZE_FLAG | Hooks.BEFORE_SWAP_FLAG | Hooks.AFTER_SWAP_FLAG | Hooks.BEFORE_SWAP_RETURNS_DELTA_FLAG | Hooks.AFTER_SWAP_RETURNS_DELTA_FLAG),
            type(RexHooks).creationCode,
            abi.encode(SQRT_PRICE_1_1, address(this))
        );

        rexHooks = new RexHooks{salt: salt}(SQRT_PRICE_1_1, address(this));
        rexHooks.bidWall().grantRole(ProtocolRoles.POSITION_MANAGER, address(rexHooks));
    }

    function test_CanGetPublicVariables() public view {
        // Check and validate our pool key
        (
            Currency currency0,
            Currency currency1,
            uint24 fee,
            int24 tickSpacing,
            IHooks hooks
        ) = rexHooks.rexNativePoolKey();

        assertEq(Currency.unwrap(currency0), address(token0));
        assertEq(Currency.unwrap(currency1), address(token1));
        assertEq(fee, 0);
        assertEq(tickSpacing, 60);
        assertEq(address(hooks), address(rexHooks));

        // Validate our immutable variables
        assertEq(rexHooks.nativeToken(), address(token0));
        assertEq(rexHooks.rexToken(), address(token1));

        // Validate our constants
        assertEq(rexHooks.MIN_DISTRIBUTE_THRESHOLD(), 0.001 ether);
        assertEq(rexHooks.BASE_SWAP_FEE(), 1_00);
    }

    function test_CanGetHookPermissions() public view {
        Hooks.Permissions memory permissions = rexHooks.getHookPermissions();

        assertEq(permissions.beforeInitialize, true);
        assertEq(permissions.beforeSwap, true);
        assertEq(permissions.afterSwap, true);
        assertEq(permissions.beforeSwapReturnDelta, true);
        assertEq(permissions.afterSwapReturnDelta, true);

        assertEq(permissions.afterInitialize, false);
        assertEq(permissions.beforeAddLiquidity, false);
        assertEq(permissions.afterAddLiquidity, false);
        assertEq(permissions.beforeRemoveLiquidity, false);
        assertEq(permissions.afterRemoveLiquidity, false);
        assertEq(permissions.beforeDonate, false);
        assertEq(permissions.afterDonate, false);
        assertEq(permissions.afterAddLiquidityReturnDelta, false);
        assertEq(permissions.afterRemoveLiquidityReturnDelta, false);
    }

    function test_CannotInitializeDirectly(uint160 _initialSqrtPriceX96) public {
        _assumeValidSqrtPriceX96(_initialSqrtPriceX96);

        vm.expectRevert();
        poolManager.initialize({
            key: PoolKey({
                currency0: Currency.wrap(address(token0)),
                currency1: Currency.wrap(address(token1)),
                fee: 0,
                tickSpacing: 60,
                hooks: IHooks(address(rexHooks))
            }),
            sqrtPriceX96: _initialSqrtPriceX96
        });
    }

    function test_CanSwap(uint256 _seed) public {
        // Ensure we have enough tokens for liquidity and approve them for our {PoolManager}
        deal(address(token0), address(this), 10e27);
        deal(address(token1), address(this), 10e27);
        token0.approve(address(poolModifyPosition), type(uint256).max);
        token1.approve(address(poolModifyPosition), type(uint256).max);

        (
            Currency currency0,
            Currency currency1,
            uint24 fee,
            int24 tickSpacing,
            IHooks hooks
        ) = rexHooks.rexNativePoolKey();

        PoolKey memory poolKey = PoolKey(currency0, currency1, fee, tickSpacing, hooks);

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

        token0.approve(address(poolSwap), type(uint256).max);
        token1.approve(address(poolSwap), type(uint256).max);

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
        // Ensure we have enough tokens for liquidity and approve them for our {PoolManager}
        deal(address(token0), address(this), 10e27);
        deal(address(token1), address(this), 10e27);
        token0.approve(address(poolModifyPosition), type(uint256).max);
        token1.approve(address(poolModifyPosition), type(uint256).max);

        (
            Currency currency0,
            Currency currency1,
            uint24 fee,
            int24 tickSpacing,
            IHooks hooks
        ) = rexHooks.rexNativePoolKey();

        PoolKey memory poolKey = PoolKey(currency0, currency1, fee, tickSpacing, hooks);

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

        token0.approve(address(poolSwap), type(uint256).max);
        token1.approve(address(poolSwap), type(uint256).max);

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

    function _assumeValidSqrtPriceX96(uint160 _initialSqrtPriceX96) internal pure {
        vm.assume(_initialSqrtPriceX96 >= TickMath.MIN_SQRT_PRICE);
        vm.assume(_initialSqrtPriceX96 < TickMath.MAX_SQRT_PRICE);
    }

}
