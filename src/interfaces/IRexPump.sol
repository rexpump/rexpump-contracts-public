// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {PositionManager} from "@rexpump/PositionManager.sol";


interface IRexPump {

    function rexpump(PositionManager.RexPumpParams calldata) external returns (address memecoin_, address payable memecoinTreasury_, uint256 tokenId_);

}
