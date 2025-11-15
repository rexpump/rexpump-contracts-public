// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Ownable} from "@solady/auth/Ownable.sol";

import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";

import {RexPumpFeeExemption} from "@rexpump/price/RexPumpFeeExemption.sol";
import {TokenSupply} from "@rexpump/libraries/TokenSupply.sol";

import {IInitialPrice} from "@rexpump-interfaces/IInitialPrice.sol";


/**
 * This contract defines an initial rexpump price by calling on a value already set by the
 * Owner. This is a very simple implementation that sets an ETH : Token price.
 */
contract InitialPrice is IInitialPrice, Ownable {

    event RexPumpFeeThresholdUpdated(uint256 _rexpumpFeeThreshold);
    event InitialSqrtPriceX96Updated(uint160 _unflipped, uint160 _flipped);

    /**
     * The struct of data that should be passed from the rexpumping flow to define the
     * desired market cap when a token is rexpumping.
     *
     * @member usdcMarketCap The USDC price of the token market cap
     */
    struct InitialPriceParams {
        uint256 usdcMarketCap;
    }

    /// Stores the initial `sqrtPriceX96` that will be used for each pool
    struct InitialSqrtPriceX96 {
        uint160 unflipped;
        uint160 flipped;
    }

    /// Our starting token sqrtPriceX96
    InitialSqrtPriceX96 internal _initialSqrtPriceX96;

    /// The minimum rexpump price that would incur a rexpumping fee
    uint256 public rexpumpFeeThreshold;

    /// Our static rexpumping fee
    uint256 public immutable rexpumpFee;

    /// The {RexPumpFeeExemption} contract
    RexPumpFeeExemption public immutable rexpumpFeeExemption;

    /**
     * Sets the owner of this contract that will be allowed to update the `_initialSqrtPriceX96`.
     *
     * @param _rexpumpFee The fee to pay when rexpumping in ETH
     * @param _protocolOwner The address of the owner
     * @param _rexpumpFeeExemption The {RexPumpFeeExemption} contract address
     */
    constructor (uint256 _rexpumpFee, address _protocolOwner, address _rexpumpFeeExemption) {
        // Set our rexpump fee
        rexpumpFee = _rexpumpFee;

        // Register our {RexPumpFeeExemption}
        rexpumpFeeExemption = RexPumpFeeExemption(_rexpumpFeeExemption);

        // Grant ownership permissions to the caller
        _initializeOwner(_protocolOwner);
    }

    /**
     * Sets a flat RexPumping fee of 1 finney.
     *
     * @param _sender The address rexpumping, which may be excluded from rexpumping fees
     *
     * @return uint The fee taken from the user for RexPumping a token
     */
    function getRexpumpingFee(address _sender, bytes calldata _initialPriceParams) public view returns (uint256) {
        // Decode our initial price parameters to give the USDC value requested
        (InitialPriceParams memory params) = abi.decode(_initialPriceParams, (InitialPriceParams));

        // If the fee is below our set threshold, then we want to exclude the fee
        if (params.usdcMarketCap <= rexpumpFeeThreshold) {
            return 0;
        }

        // Check if our `_sender` is fee excluded
        if (rexpumpFeeExemption.feeExcluded(_sender)) {
            return 0;
        }

        return rexpumpFee;
    }

    /**
     * Gets the ETH value of the desired market cap against the sqrtPriceX96.
     *
     * @return uint The ETH value of the market cap
     */
    function getMarketCap(bytes calldata _initialPriceParams) public view returns (uint256) {
        uint160 sqrtPriceX96 = getSqrtPriceX96(msg.sender, false, _initialPriceParams);

        if (sqrtPriceX96 <= type(uint128).max) {
            uint256 ratioX192 = uint256(sqrtPriceX96) * sqrtPriceX96;
            return FullMath.mulDiv(1 << 192, TokenSupply.INITIAL_SUPPLY, ratioX192);
        } else {
            uint256 ratioX128 = FullMath.mulDiv(sqrtPriceX96, sqrtPriceX96, 1 << 64);
            return FullMath.mulDiv(1 << 128, TokenSupply.INITIAL_SUPPLY, ratioX128);
        }
    }

    /**
     * Retrieves the stored `_initialSqrtPriceX96` value and provides the flipped or unflipped
     * `sqrtPriceX96` value.
     *
     * @param _flipped If the PoolKey currencies are flipped
     *
     * @return uint160 The `sqrtPriceX96` value
     */
    function getSqrtPriceX96(address /* _sender */, bool _flipped, bytes calldata /* _initialPriceParams */) public view returns (uint160) {
        return _flipped ? _initialSqrtPriceX96.flipped : _initialSqrtPriceX96.unflipped;
    }

    /**
     * Updates the `_initialSqrtPriceX96` value for all future rexpumped tokens.
     *
     * @dev This can only be called by the contract owner
     *
     * @param _sqrtPriceX96 The new `_initialSqrtPriceX96` value
     */
    function setSqrtPriceX96(InitialSqrtPriceX96 memory _sqrtPriceX96) public onlyOwner {
        _initialSqrtPriceX96 = _sqrtPriceX96;
        emit InitialSqrtPriceX96Updated(_sqrtPriceX96.unflipped, _sqrtPriceX96.flipped);
    }

    /**
     * Allows the `rexpumpFeeThreshold` to be updated.
     *
     * @param _rexpumpFeeThreshold The new rexpump fee threshold
     */
    function setRexPumpFeeThreshold(uint256 _rexpumpFeeThreshold) public onlyOwner {
        rexpumpFeeThreshold = _rexpumpFeeThreshold;
        emit RexPumpFeeThresholdUpdated(_rexpumpFeeThreshold);
    }

    /**
     * Override to return true to make `_initializeOwner` prevent double-initialization.
     *
     * @return bool Set to `true` to prevent owner being reinitialized.
     */
    function _guardInitializeOwner() internal pure virtual override returns (bool) {
        return true;
    }

}
