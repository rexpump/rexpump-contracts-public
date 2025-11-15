// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Ownable} from "@solady/auth/Ownable.sol";

import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {Currency, CurrencyLibrary} from "@uniswap/v4-core/src/types/Currency.sol";
import {IHooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {LiquidityAmounts} from "@uniswap/v4-core/test/utils/LiquidityAmounts.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";

import {CurrencySettler} from "@rexpump/libraries/CurrencySettler.sol";
import {BaseSubscriber} from "@rexpump/subscribers/Base.sol";
import {TickFinder} from "@rexpump/types/TickFinder.sol";

import {INATIVE} from "@rexpump-interfaces/INATIVE.sol";


/**
 * Collects ETH and nativeToken from external contracts and when a certain threshold is reached
 * then the total amount will be spent on buying $REX token from a specified PoolKey and
 * burning it.
 */
contract BuyBackAndBurnRex is BaseSubscriber, Ownable {

    using CurrencyLibrary for Currency;
    using CurrencySettler for Currency;
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;
    using TickFinder for int24;

    event BurnBabyBurn(uint256 _rexBurned);
    event EthBalanceUpdated(uint256 _ethBalance);
    event PoolKeyUpdated(PoolKey _poolKey);
    event ThresholdUpdated(uint256 _ethThreshold);

    /**
     * Stores the buy position information.
     *
     * @member initialized If the BidWall has been initialized
     * @member tickLower The current lower tick of the BidWall
     * @member tickUpper The current upper tick of the BidWall
     * @member spent ..
     * @member burned ..
     */
    struct PositionInfo {
        bool initialized;
        int24 tickLower;
        int24 tickUpper;
        uint256 spent;
        uint256 burned;
    }

    /// The `dEaD` address to burn our $REX tokens to
    address public constant BURN_ADDRESS = 0x000000000000000000000000000000000000dEaD;

    /// The amount of ETH that must be reached before buying $REX
    uint256 public ethThreshold;

    /// The NATIVE contract that is used by the RexPump protocol
    INATIVE public immutable nativeToken;

    /// The $REX PoolKey that we will be making buys against
    PoolKey public rexPoolKey;

    /// The {PoolManager} contract
    IPoolManager public immutable poolManager;

    /// The buy position information
    PositionInfo public positionInfo;

    /// Stores the last recorded ETH balance for event emissions
    uint256 internal _storedEthBalance;

    /**
     * Sets our {Notifier} to parent contract to lock down calls and references our NATIVE
     * contract address.
     */
    constructor (address _nativeToken, address _poolManager, address _notifier) BaseSubscriber(_notifier) {
        nativeToken = INATIVE(_nativeToken);
        poolManager = IPoolManager(_poolManager);

        // Set our initial ETH threshold and emit the corresponding event
        ethThreshold = 1 ether;
        emit ThresholdUpdated(ethThreshold);

        _initializeOwner(msg.sender);
    }

    /**
     * Called when the contract is subscribed to the Notifier.
     *
     * We have no subscription requirements, so we can just confirm immediately.
     *
     * @dev This must return `true` to be subscribed.
     */
    function subscribe(bytes memory /* _data */) public view override onlyNotifier returns (bool) {
        return true;
    }

    /**
     * If we have reached a specific threshold of combined ETH and nativeToken then we make a swap
     * to buy $REX tokens and then burn them.
     *
     * @dev Called when `afterSwap` is triggered.
     *
     * @param _key The notification key
     */
    function notify(PoolId /* _poolId */, bytes4 _key, bytes calldata /* _data */) public override onlyNotifier {
        // We only want to deal with the `afterSwap` key
        if (_key != IHooks.afterSwap.selector) {
            return;
        }

        // Find the combined balance of nativeToken (ETH will be converted to nativeToken on receipt)
        uint256 ethBalance = nativeToken.balanceOf(address(this));

        // If the eth balance has changed since the last time we hit this notification, then we
        // want to send an updated event to notify.

        // Confirm that we have surpassed the defined threshold
        if (ethBalance < ethThreshold) {
            // If we have not crossed the threshold, then we won't hit this check at the end of
            // this function call due to exiting early. For this reason we call it within this
            // conditional.
            _emitEthBalance(ethBalance);
            return;
        }

        // Confirm that we have a valid PoolKey
        if (rexPoolKey.tickSpacing == 0) {
            _emitEthBalance(ethBalance);
            return;
        }

        /**
         * We need to create a liquidity position that puts ETH into a position. This means
         * that we will be creating a token buy position 1 tick under the current, just like
         * the {BidWall} contract does.
         *
         * If we have an existing position then we need to withdraw from this and recreate
         * the position with the combined ETH.
         */

        // Check if the native token is `currency0`
        bool nativeIsZero = address(nativeToken) == Currency.unwrap(rexPoolKey.currency0);

        // If our position has already been initialized, then we need to remove any
        // existing liquidity to get any earned REX and recover any unspent ETH.
        if (positionInfo.initialized) {
            // Get our existing liquidity for the position
            (uint128 liquidityBefore,,) = poolManager.getPositionInfo({
                poolId: rexPoolKey.toId(),
                owner: address(this),
                tickLower: positionInfo.tickLower,
                tickUpper: positionInfo.tickUpper,
                salt: ""
            });

            // Remove the current liquidity from our position
            _modifyAndSettleLiquidity({
                _tickLower: positionInfo.tickLower,
                _tickUpper: positionInfo.tickUpper,
                _liquidityDelta: -int128(liquidityBefore)
            });
        } else {
            // Mark our position as initialized
            positionInfo.initialized = true;
        }

        // Increase our spent balance
        positionInfo.spent += ethBalance;

        // If we have any REX tokens held in our contract, then we want to burn them
        Currency rexToken = (nativeIsZero) ? rexPoolKey.currency1 : rexPoolKey.currency0;
        uint256 tokenBalance = rexToken.balanceOfSelf();
        if (tokenBalance != 0) {
            rexToken.transfer(BURN_ADDRESS, tokenBalance);
            positionInfo.burned += tokenBalance;
            emit BurnBabyBurn(tokenBalance);
        }

        // Get the current tick from the pool
        (, int24 currentTick,,) = poolManager.getSlot0(rexPoolKey.toId());

        // Determine a base tick just outside of the current tick
        int24 baseTick = nativeIsZero ? currentTick + 1 : currentTick - 1;

        // Calculate the new tick range and liquidity values
        int24 newTickLower;
        int24 newTickUpper;
        uint128 liquidityDelta;

        if (nativeIsZero) {
            newTickLower = baseTick.validTick(false);
            newTickUpper = newTickLower + TickFinder.TICK_SPACING;
            liquidityDelta = LiquidityAmounts.getLiquidityForAmount0({
                sqrtPriceAX96: TickMath.getSqrtPriceAtTick(newTickLower),
                sqrtPriceBX96: TickMath.getSqrtPriceAtTick(newTickUpper),
                amount0: ethBalance
            });
        } else {
            newTickUpper = baseTick.validTick(true);
            newTickLower = newTickUpper - TickFinder.TICK_SPACING;
            liquidityDelta = LiquidityAmounts.getLiquidityForAmount1({
                sqrtPriceAX96: TickMath.getSqrtPriceAtTick(newTickLower),
                sqrtPriceBX96: TickMath.getSqrtPriceAtTick(newTickUpper),
                amount1: ethBalance
            });
        }

        // Modify the liquidity to add our position
        _modifyAndSettleLiquidity({
            _tickLower: newTickLower,
            _tickUpper: newTickUpper,
            _liquidityDelta: int128(liquidityDelta)
        });

        // Update the position tick range
        positionInfo.tickLower = newTickLower;
        positionInfo.tickUpper = newTickUpper;

        // After modifying liquidity, check our updated ETH balance
        _emitEthBalance(nativeToken.balanceOf(address(this)));
    }

    /**
     * Updates the ETH threshold that must be reached to trigger a buy back.
     *
     * @dev This can only be called by the contract Owner.
     *
     * @param _ethThreshold The new ETH threshold
     */
    function setEthThreshold(uint256 _ethThreshold) public onlyOwner {
        ethThreshold = _ethThreshold;
        emit ThresholdUpdated(_ethThreshold);
    }

    /**
     * Updates the $REX PoolKey that actions the swap.
     *
     * @dev This can only be called by the contract Owner.
     *
     * @param _poolKey The new ETH threshold
     */
    function setPoolKey(PoolKey memory _poolKey) public onlyOwner {
        rexPoolKey = _poolKey;
        emit PoolKeyUpdated(_poolKey);
    }

    /**
     * This function will only be called by other functions via the PositionManager, which will already
     * hold the Uniswap V4 PoolManager key. It is for this reason we can interact openly with the
     * Uniswap V4 protocol without requiring a separate callback.
     *
     * @param _tickLower The lower tick of our BidWall position
     * @param _tickUpper The upper tick of our BidWall position
     * @param _liquidityDelta The liquidity delta modifying the position
     */
    function _modifyAndSettleLiquidity(
        int24 _tickLower,
        int24 _tickUpper,
        int128 _liquidityDelta
    ) internal {
        (BalanceDelta delta_,) = poolManager.modifyLiquidity({
            key: rexPoolKey,
            params: IPoolManager.ModifyLiquidityParams({
                tickLower: _tickLower,
                tickUpper: _tickUpper,
                liquidityDelta: _liquidityDelta,
                salt: ""
            }),
            hookData: ""
        });

        if (delta_.amount0() < 0) {
            rexPoolKey.currency0.settle(poolManager, address(this), uint128(-delta_.amount0()), false);
        } else if (delta_.amount0() > 0) {
            poolManager.take(rexPoolKey.currency0, address(this), uint128(delta_.amount0()));
        }

        if (delta_.amount1() < 0) {
            rexPoolKey.currency1.settle(poolManager, address(this), uint128(-delta_.amount1()), false);
        } else if (delta_.amount1() > 0) {
            poolManager.take(rexPoolKey.currency1, address(this), uint128(delta_.amount1()));
        }
    }

    /**
     * Checks the nativeToken balance held by the contract and emits an event if it has changed.
     */
    function _emitEthBalance(uint256 _ethBalance) internal {
        if (_ethBalance == _storedEthBalance) {
            return;
        }

        // Update our internally stored ETH balance and emit our event
        _storedEthBalance = _ethBalance;
        emit EthBalanceUpdated(_ethBalance);
    }

    /**
     * The contract should be able to receive ETH from any source.
     */
    receive () external payable {
        // Convert any ETH that we receive into NATIVE
        nativeToken.deposit{value: msg.value}(0);
    }

}
