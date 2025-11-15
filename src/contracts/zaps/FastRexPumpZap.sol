// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {PositionManager} from "@rexpump/PositionManager.sol";
import {TokenSupply} from "@rexpump/libraries/TokenSupply.sol";

/**
 * This zap allows the creator to instantly rexpump their coin, without any deployment fees,
 * with the following settings:
 *
 * - $10k starting market cap
 * - 60% of the total supply goes to the fair launch
 * - fair launch starts instantly
 * - 80% dev / 20% community split
 */
contract FastRexPumpZap {

    /**
     * Parameters required when rexpumping a new token.
     *
     * @member name Name of the token
     * @member symbol Symbol of the token
     * @member tokenUri The generated ERC721 token URI
     * @member creator The address that will receive the ERC721 ownership
     */
    struct FastRexPumpParams {
        string name;
        string symbol;
        string tokenUri;
        address creator;
    }

    /// The RexPump {PositionManager} contract
    PositionManager public immutable positionManager;

    /// The share that the creator will receive
    uint24 public constant CREATOR_FEE_ALLOCATION = 80_00;

    /// The USDC market cap of the rexpumped coins
    uint256 public constant USDC_MARKET_CAP = 10_000e6;

    /// The supply of the fair launch (60% of the total supply)
    uint256 public constant FAIR_LAUNCH_SUPPLY = TokenSupply.INITIAL_SUPPLY * 60 / 100;

    /**
     * Assigns the immutable contracts used by the zap.
     *
     * @param _positionManager RexPump {PositionManager}
     */
    constructor (PositionManager _positionManager) {
        positionManager = _positionManager;
    }

    /**
     * RexPumps a token using a subset of the traditional rexpump parameters and filling the
     * rest with standardised values.
     */
    function rexpump(FastRexPumpParams calldata _params) external returns (address memecoin_) {
        memecoin_ = positionManager.rexpump(
            PositionManager.RexPumpParams({
                // Variable parameters
                name: _params.name,
                symbol: _params.symbol,
                tokenUri: _params.tokenUri,
                creator: _params.creator,

                // Fixed rexpump parameters
                creatorFeeAllocation: CREATOR_FEE_ALLOCATION,
                initialTokenFairLaunch: FAIR_LAUNCH_SUPPLY,
                fairLaunchDuration: 30 minutes,
                premineAmount: 0,
                rexpumpAt: 0,
                initialPriceParams: abi.encode(USDC_MARKET_CAP),
                feeCalculatorParams: bytes("")
            })
        );
    }
}
