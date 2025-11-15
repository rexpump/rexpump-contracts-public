// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {MockERC20} from "@uniswap/v4-core/lib/forge-std/src/mocks/MockERC20.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {IHooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";

import {FairLaunch} from "@rexpump/hooks/FairLaunch.sol";
import {IndexerSubscriber} from "@rexpump/subscribers/Indexer.sol";
import {PositionManager} from "@rexpump/PositionManager.sol";

import {IFeeCalculator} from "@rexpump-interfaces/IFeeCalculator.sol";

import {RexPumpTest} from "../RexPumpTest.sol";


contract IndexerTest is RexPumpTest {

    using PoolIdLibrary for PoolKey;

    // Define our legacy struct
    struct LegacyRexPumpParams {
        string name;
        string symbol;
        string tokenUri;
        uint256 initialTokenFairLaunch;
        uint256 premineAmount;
        address creator;
        uint24 creatorFeeAllocation;
        uint256 rexpumpAt;
        bytes initialPriceParams;
        bytes feeCalculatorParams;
    }

    constructor () {
        // Deploy our platform
        _deployPlatform();

        // We subscribe our indexer during our test environment setup, so we need to
        // unsubscribe it ahead of our tests
        positionManager.notifier().unsubscribe(address(indexer));
    }

    function test_CanIndex() public {
        _deploySubscriber();
        _setNotifier();

        (address memecoin, uint256 tokenId, PoolKey memory poolKey) = _rexpumpToken();

        (address indexedRexPump, address indexedMemecoin,, uint256 indexedTokenId) = indexer.poolIndex(poolKey.toId());
        assertEq(indexedRexPump, address(rexpump));
        assertEq(indexedMemecoin, memecoin);
        assertEq(indexedTokenId, tokenId);
    }

    function test_CannotIndexWithoutNotifierRexPump() public {
        (,, PoolKey memory poolKey) = _rexpumpToken();
        (address indexedRexPump, address indexedMemecoin,, uint256 indexedTokenId) = indexer.poolIndex(poolKey.toId());
        assertEq(indexedRexPump, address(0));
        assertEq(indexedMemecoin, address(0));
        assertEq(indexedTokenId, 0);
    }

    function test_CanAddIndex() public {
        (address memecoin1, uint256 tokenId1, PoolKey memory poolKey1) = _rexpumpToken();
        (address memecoin2, uint256 tokenId2, PoolKey memory poolKey2) = _rexpumpToken();

        _deploySubscriber();
        _setNotifier();

        IndexerSubscriber.AddIndexParams[] memory indexParams = new IndexerSubscriber.AddIndexParams[](1);
        uint256[] memory tokenIds = new uint256[](2);
        tokenIds[0] = tokenId1;
        tokenIds[1] = tokenId2;
        indexParams[0] = IndexerSubscriber.AddIndexParams({
            rexpump: address(rexpump),
            tokenIds: tokenIds
        });

        indexer.addIndex(indexParams);

        (address indexedRexPump, address indexedMemecoin,, uint256 indexedTokenId) = indexer.poolIndex(poolKey1.toId());
        assertEq(indexedRexPump, address(rexpump));
        assertEq(indexedMemecoin, memecoin1);
        assertEq(indexedTokenId, tokenId1);

        (indexedRexPump, indexedMemecoin,, indexedTokenId) = indexer.poolIndex(poolKey2.toId());
        assertEq(indexedRexPump, address(rexpump));
        assertEq(indexedMemecoin, memecoin2);
        assertEq(indexedTokenId, tokenId2);
    }

    function test_CanIndexDeletedToken() public {
        // Ensure that our indexer is set up correctly
        _deploySubscriber();
        _setNotifier();

        // Create our base token
        (address memecoin, uint256 tokenId, PoolKey memory poolKey) = _rexpumpToken();

        // Burn the token
        rexpump.burn(tokenId);

        // Get the poolIndex information from the indexer
        (address indexedRexPump, address indexedMemecoin,, uint256 indexedTokenId) = indexer.poolIndex(poolKey.toId());

        // We should expect the usual information, but the tokenId should be 0 as it was burned
        assertEq(indexedRexPump, address(rexpump));
        assertEq(indexedMemecoin, memecoin);
        assertEq(indexedTokenId, 0);
    }

    function _deploySubscriber() internal {
        positionManager.notifier().subscribe(address(indexer), "");
    }

    function _setNotifier() internal {
        indexer.setNotifierRexPump(address(positionManager.notifier()), address(rexpump));
    }

    function _rexpumpToken() internal returns (address memecoin_, uint256 tokenId_, PoolKey memory poolKey_) {
        memecoin_ = positionManager.rexpump(PositionManager.RexPumpParams("name", "symbol", "https://token.gg/", supplyShare(50), 30 minutes, 0, address(this), 50_00, 0, abi.encode(""), abi.encode(1_000)));
        tokenId_ = rexpump.tokenId(memecoin_);
        poolKey_ = PoolKey({
            currency0: Currency.wrap(address(nativeToken)),
            currency1: Currency.wrap(memecoin_),
            fee: 0,
            tickSpacing: TICK_SPACING,
            hooks: IHooks(address(positionManager))
        });
    }

}
