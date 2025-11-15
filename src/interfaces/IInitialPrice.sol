// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {RexPumpFeeExemption} from "@rexpump/price/RexPumpFeeExemption.sol";


interface IInitialPrice {

    function rexpumpFeeExemption() external returns (RexPumpFeeExemption);

    function getRexpumpingFee(address _sender, bytes calldata _initialPriceParams) external view returns (uint256);

    function getMarketCap(bytes calldata _initialPriceParams) external view returns (uint256);

    function getSqrtPriceX96(address _sender, bool _flipped, bytes calldata _initialPriceParams) external view returns (uint160);

}
