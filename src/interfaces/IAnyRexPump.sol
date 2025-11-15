// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {AnyPositionManager} from "@rexpump/AnyPositionManager.sol";


interface IAnyRexPump {

    function tokenId(address _memecoin) external view returns (uint256 tokenId_);

    function rexpump(AnyPositionManager.RexPumpParams calldata) external returns (address payable memecoinTreasury_, uint256 tokenId_);

    function creator(address _memecoin) external view returns (address creator_);

    function memecoinTreasury(address _memecoin) external view returns (address payable memecoinTreasury_);

}
