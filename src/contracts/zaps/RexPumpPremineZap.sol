// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {SafeTransferLib} from "@solady/utils/SafeTransferLib.sol";

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {IHooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {SafeCast} from "@uniswap/v4-core/src/libraries/SafeCast.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";

import {RexPump} from "@rexpump/RexPump.sol";
import {PoolSwap} from "@rexpump/zaps/PoolSwap.sol";
import {PositionManager} from "@rexpump/PositionManager.sol";
import {TokenSupply} from "@rexpump/libraries/TokenSupply.sol";

import {IFeeCalculator} from "@rexpump-interfaces/IFeeCalculator.sol";
import {INATIVE} from "@rexpump-interfaces/INATIVE.sol";


/**
 * This zap allows the creator to rexpump their coin, whilst also purchasing some of their
 * initial fair launch supply during the same transaction.
 */
contract RexPumpPremineZap {

    using SafeCast for uint;

    /// The RexPump {PositionManager} contract
    PositionManager public immutable positionManager;
    RexPump public immutable rexpumpContract;

    /// The underlying nativeToken token paired against the created token
    INATIVE public immutable nativeToken;

    /// The swap contract being used to perform the token buy
    PoolSwap public immutable poolSwap;

    /**
     * Assigns the immutable contracts used by the zap.
     *
     * @param _positionManager RexPump {PositionManager}
     * @param _rexpumpContract RexPump contract
     * @param _nativeToken Underlying nativeToken token
     * @param _poolSwap Swap contract
     */
    constructor (
        PositionManager _positionManager,
        address _rexpumpContract,
        address _nativeToken,
        PoolSwap _poolSwap
    ) {
        positionManager = _positionManager;
        rexpumpContract = RexPump(_rexpumpContract);
        nativeToken = INATIVE(_nativeToken);
        poolSwap = _poolSwap;
    }

    /**
     * RexPumps a new token and premines some tokens for the creator in exchange for ETH.
     *
     * @return memecoin_ The created ERC20 token address
     * @return ethSpent_ The amount of ETH spent during the premine
     */
    function rexpump(PositionManager.RexPumpParams calldata _params) external payable returns (address memecoin_, uint256 ethSpent_) {
        // RexPump new token
        memecoin_ = positionManager.rexpump{value: msg.value}(_params);

        // Capture the PoolKey that was created during the 'rexpump'
        PoolKey memory poolKey = positionManager.poolKey(memecoin_);

        // Buy tokens from the fair launch pool
        if (_params.premineAmount != 0) {
            ethSpent_ = _buyTokens(poolKey, _params.premineAmount, payable(address(this)).balance, memecoin_);
        }

        // Refund the remaining ETH
        uint256 remainingBalance = payable(address(this)).balance;
        if (remainingBalance > 0) {
            SafeTransferLib.safeTransferETH(msg.sender, remainingBalance);
        }
    }

    /**
     * Swaps ETH into memecoin from the fair launch pool.
     *
     * @param _poolKey The `PoolKey` that was rexpumped
     * @param _premineAmount The amount of tokens the user wants to purchase from initial supply
     * @param _ethAmount The amount of ETH that the user wants to spend
     * @param _memecoin The memecoin that was rexpumped
     */
    function _buyTokens(
        PoolKey memory _poolKey,
        uint256 _premineAmount,
        uint256 _ethAmount,
        address _memecoin
    ) internal returns (uint256 flETHSwapped_) {
        // Wrapping ETH into nativeToken
        nativeToken.deposit{value: _ethAmount}(0);

        // Swap nativeToken directly for {Memecoin}
        flETHSwapped_ = _buyViaPoolSwap(_poolKey, _premineAmount, _ethAmount);

        // Transfer premined tokens to creator
        IERC20(_memecoin).transfer(msg.sender, _premineAmount);

        // If there is ETH remaining after the user has made their swap, then we want
        // to unwrap it back into ETH so that the calling function can return it.
        uint256 remainingETH = _ethAmount - flETHSwapped_;
        if (remainingETH > 0) {
            nativeToken.withdraw(remainingETH);
        }
    }

    /**
     * Triggers the token purchase against our swap pool.
     *
     * @param _poolKey The PoolKey we are buying the memecoin from
     * @param _premineAmount The amount of tokens the user wants to purchase from initial supply
     * @param _nativeTokenAmount The amount of nativeToken that the user wants to spend
     */
    function _buyViaPoolSwap(
        PoolKey memory _poolKey,
        uint256 _premineAmount,
        uint256 _nativeTokenAmount
    ) internal returns (uint256 flETHSwapped_) {
        // Check if we have a flipped pool
        bool flipped = Currency.unwrap(_poolKey.currency0) != address(nativeToken);

        // Give {PoolSwap} unlimited nativeToken allowance if we don't already have a
        // sufficient allowance.
        if (nativeToken.allowance(address(this), address(poolSwap)) < _nativeTokenAmount) {
            nativeToken.approve(address(poolSwap), type(uint256).max);
        }

        // Action our swap on the {PoolSwap} contract with max range
        BalanceDelta delta = poolSwap.swap({
            _key: _poolKey,
            _params: IPoolManager.SwapParams({
                zeroForOne: !flipped,
                amountSpecified: _premineAmount.toInt256(),
                sqrtPriceLimitX96: !flipped
                    ? TickMath.MIN_SQRT_PRICE + 1
                    : TickMath.MAX_SQRT_PRICE - 1
            })
        });

        // Calculate the amount of nativeToken swapped from the delta
        flETHSwapped_ = uint128(!flipped ? -delta.amount0() : -delta.amount1());
    }

    /**
     * Calculates the fee that will be required to use the zap with the specified premine. This allows
     * for a slippage amount to be set, just incase we want to provide some buffer on the call.
     *
     * @param _premineAmount The number of tokens to be premined
     * @param _slippage The slippage percentage with 2dp
     *
     * @return ethRequired_ The amount of ETH that will be required
     */
    function calculateFee(uint256 _premineAmount, uint256 _slippage, bytes calldata _initialPriceParams) public view returns (uint256 ethRequired_) {
        // Market cap / total supply * premineAmount + swapFee
        uint256 premineCost = positionManager.getRexpumpingMarketCap(_initialPriceParams) * _premineAmount / TokenSupply.INITIAL_SUPPLY;

        // Create a fake pool key, just to generate an non-existant ID to check against
        PoolKey memory fakePoolKey = PoolKey({
            currency0: Currency.wrap(address(0)),
            currency1: Currency.wrap(address(0)),
            fee: 0,
            tickSpacing: 60,
            hooks: IHooks(address(0))
        });

        // Calculate swap fee
        IFeeCalculator feeCalculator = positionManager.getFeeCalculator(true);
        uint24 baseSwapFee = positionManager.getPoolFeeDistribution(fakePoolKey.toId()).swapFee;
        if (address(feeCalculator) != address(0)) {
            baseSwapFee = feeCalculator.determineSwapFee({
                _poolKey: fakePoolKey,
                _params: IPoolManager.SwapParams({
                    zeroForOne: false,
                    amountSpecified: _premineAmount.toInt256(),
                    sqrtPriceLimitX96: TickMath.MAX_SQRT_PRICE
                }),
                _baseFee: baseSwapFee
            });
        }

        // Set our base requirement of fee and premine market cost
        ethRequired_ = positionManager.getRexpumpingFee(_initialPriceParams) + premineCost;

        // Add our fee if present
        if (baseSwapFee != 0) {
            ethRequired_ += premineCost * baseSwapFee / 100_00;
        }

        // Add slippage
        if (_slippage != 0) {
            ethRequired_ += ethRequired_ * _slippage / 100_00;
        }
    }

    /**
     * To receive ETH from nativeToken on withdraw.
     */
    receive() external payable {}

}
