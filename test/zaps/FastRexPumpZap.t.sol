// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {FastRexPumpZap} from "@rexpump/zaps/FastRexPumpZap.sol";

import {IMemecoin} from "@rexpump-interfaces/IMemecoin.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";

import {RexPumpTest} from "test/RexPumpTest.sol";

contract FastRexPumpZapTests is RexPumpTest {

    using PoolIdLibrary for PoolKey;

    constructor () {
        // Deploy our platform
        _deployPlatform();
    }

    function test_CanFastRexPump(bool _flipped) public flipTokens(_flipped) {
        address memecoin = fastRexPumpZap.rexpump(FastRexPumpZap.FastRexPumpParams({
            name: "Token Name",
            symbol: "TOKEN",
            tokenUri: "https://rexpump.gg/",
            creator: address(this)
        }));

        PoolId poolId = positionManager.poolKey(memecoin).toId();

        // Confirm the fair launch supply
        assertEq(fairLaunch.fairLaunchInfo(poolId).supply, 60e27, "Fair launch supply is not 60% of the total supply");

        // Confirm that the fair launch has started
        assertEq(fairLaunch.inFairLaunchWindow(poolId), true, "Fair launch has not started");

        // Confirm the creator
        uint256 tokenId = rexpump.tokenId(memecoin);
        assertEq(rexpump.ownerOf(tokenId), address(this), "Creator is not the owner of the memecoin");

        // Confirm the memecoin metadata
        assertEq(IMemecoin(memecoin).name(), "Token Name");
        assertEq(IMemecoin(memecoin).symbol(), "TOKEN");
        assertEq(IMemecoin(memecoin).tokenURI(), "https://rexpump.gg/");
    }
}
