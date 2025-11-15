// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {EnumerableSet} from "@openzeppelin/contracts/utils/structs/EnumerableSet.sol";

import {PoolId} from "@uniswap/v4-core/src/types/PoolId.sol";

import {ManagerFeeEscrow} from "@rexpump/libraries/ManagerFeeEscrow.sol";
import {TreasuryManagerFactory} from "@rexpump/treasury/managers/TreasuryManagerFactory.sol";

import {ITreasuryManager} from "@rexpump-interfaces/ITreasuryManager.sol";


/**
 * Extends functionality to allow the manager to allocate fees to creators that provide their
 * memestreams into the manager.
 */
abstract contract SupportsCreatorTokens {

    using EnumerableSet for EnumerableSet.UintSet;

    error CreatorShareAlreadyInitialized();
    error InvalidClaimer();
    error InvalidCreatorAddress();
    error InvalidCreatorShare();
    error UnknownPoolId();

    event CreatorShareInitialized(uint256 _creatorShare);

    /// The valid share that the split must equal
    uint256 public constant MAX_CREATOR_SHARE = 100_00000;

    /// Holds an internal ID counter
    uint256 internal _nextInternalId;

    /// The amount that a creator will receive before other recipients
    uint256 public creatorShare;

    /// Whether the creator share has been initialized
    bool internal _creatorShareInitialized;

    /// The {TreasuryManagerFactory} contract
    TreasuryManagerFactory internal immutable _treasuryManagerFactory;

    /// Stores an enumerable set of all creator's tokens
    mapping (address _creator => EnumerableSet.UintSet _creatorTokens) internal _creatorTokens;

    /// Maps a rexpump contract and tokenId to an internal ID
    mapping (uint256 _internalId => ITreasuryManager.RexPumpToken _rexpumpToken) public internalIds;
    mapping (address _rexpump => mapping (uint256 _tokenId => uint256 _internalId)) public rexpumpTokenInternalIds;

    /// Maps a rexpump contract and tokenId to the creator
    mapping (address _rexpump => mapping (uint256 _tokenId => address _creator)) public creator;

    /// Tracks the total claims for creators and tokens
    mapping (address _creator => uint256 _claimed) public creatorTotalClaimed;
    mapping (address _rexpump => mapping (uint256 _tokenId => uint256 _claimed)) public tokenTotalClaimed;

    /// Internally caches the totalFeeAllocation claim checkpoints for pools
    mapping (PoolId _poolId => uint256 _amount) internal _totalFeeAllocation;

    /// Maps a RexPumpToken to a PoolId for simple lookups
    mapping (uint256 _internalId => PoolId _poolId) public tokenPoolId;

    /**
     * Sets up the contract with the initial required contract addresses.
     *
     * @param treasuryManagerFactory The {TreasuryManagerFactory} that will launch this implementation
     */
    constructor (address treasuryManagerFactory) {
        _treasuryManagerFactory = TreasuryManagerFactory(treasuryManagerFactory);
    }

    /**
     * Validates and sets the creator share being set.
     *
     * @param _creatorShare The percentage that creators will receive from their fees (5dp)
     */
    function _setCreatorShare(uint256 _creatorShare) internal {
        // Ensure that the creator share has not already been initialized
        if (_creatorShareInitialized) {
            revert CreatorShareAlreadyInitialized();
        }

        // Ensure that the creator share is valid
        if (_creatorShare > MAX_CREATOR_SHARE) {
            revert InvalidCreatorShare();
        }

        // Set the creator share and mark it as initialized
        creatorShare = _creatorShare;
        _creatorShareInitialized = true;

        // Emit the event that the creator share has been initialized
        emit CreatorShareInitialized(_creatorShare);
    }

    /**
     * Handles a token being depositted into the manager.
     *
     * @param _rexpumpToken The RexPumpToken being depositted
     * @param _creator The creator of the RexPumpToken
     * @param _data Additional deposit data for the manager
     */
    function _setCreatorToken(ITreasuryManager.RexPumpToken calldata _rexpumpToken, address _creator, bytes calldata _data) internal {
        // Set the end-owner creator, ensuring that it is not a zero address
        if (_creator == address(0)) revert InvalidCreatorAddress();
        creator[address(_rexpumpToken.rexpump)][_rexpumpToken.tokenId] = _creator;

        // Capture the current `totalFeeAllocation` of the provided token. We cannot rely on the RexPump contract to have the
        // `poolId` function as this was introduced in RexPump 1.1. For this reason, we must manually apply the same helper
        // function logic to determine it.
        PoolId poolId = _rexpumpToken.rexpump.positionManager().poolKey(_rexpumpToken.rexpump.memecoin(_rexpumpToken.tokenId)).toId();
        _totalFeeAllocation[poolId] = ManagerFeeEscrow.totalPoolFees(poolId);

        // Increment our internalId counter and set up our internal mappings
        ++_nextInternalId;

        internalIds[_nextInternalId] = _rexpumpToken;
        rexpumpTokenInternalIds[address(_rexpumpToken.rexpump)][_rexpumpToken.tokenId] = _nextInternalId;
        _creatorTokens[_creator].add(_nextInternalId);

        // Map our PoolId for simple lookups
        tokenPoolId[_nextInternalId] = poolId;
    }

    /**
     * Helper function to show the next internalId that will be generated.
     *
     * @return The next internalId that will be assigned
     */
    function nextInternalId() public view returns (uint256) {
        return _nextInternalId + 1;
    }

    /**
     * Returns an array of all RexPumpToken data assigned to the creator.
     *
     * @param _creator The creator to retrieve the RexPumpTokens for
     *
     * @return rexpumpTokens_ The RexPumpTokens belonging to the _creator
     */
    function tokens(address _creator) public view returns (ITreasuryManager.RexPumpToken[] memory rexpumpTokens_) {
        uint256 creatorTokensLength = _creatorTokens[_creator].length();
        rexpumpTokens_ = new ITreasuryManager.RexPumpToken[](creatorTokensLength);
        for (uint256 i; i < creatorTokensLength; ++i) {
            // Convert the internalId to the RexPumpToken and pass to the claim function
            rexpumpTokens_[i] = internalIds[_creatorTokens[_creator].at(i)];
        }
    }

    /**
     * Allows the caller to check the balance of their position. This will check all of the
     * creator's tokens.
     *
     * @param _recipient The account to find the balance of
     *
     * @return balance_ The amount of ETH available to claim by the `_recipient`
     */
    function pendingCreatorFees(address _recipient) public view returns (uint256 balance_) {
        if (creatorShare == 0) {
            return 0;
        }

        for (uint256 i; i < _creatorTokens[_recipient].length(); ++i) {
            // Get the PoolId from the RexPumpToken, mapped from the internalId
            PoolId poolId = getPoolId(internalIds[_creatorTokens[_recipient].at(i)]);

            // Get the difference that the user can claim by finding the total fee allocation made
            // to this pool and reducing it by the cached internal total fee allocation.
            uint256 newTotalFeeAllocation = ManagerFeeEscrow.totalPoolFees(poolId) - _totalFeeAllocation[poolId];
            balance_ += getCreatorFee(newTotalFeeAllocation);
        }
    }

    /**
     * Makes a claim as the creator to withdraw fees to their address.
     *
     * @param _rexpumpToken The RexPumpToken being claimed against
     *
     * @return creatorAvailableClaim_ The amount claimed by the creator
     */
    function _creatorClaim(ITreasuryManager.RexPumpToken memory _rexpumpToken) internal returns (uint256 creatorAvailableClaim_) {
        // Validate that the `msg.sender` is the stored creator for the claim
        if (msg.sender != creator[address(_rexpumpToken.rexpump)][_rexpumpToken.tokenId]) {
            revert InvalidClaimer();
        }

        if (creatorShare == 0) {
            return 0;
        }

        // Get the PoolId from the RexPumpToken
        PoolId poolId = getPoolId(_rexpumpToken);

        // Get the difference that the user can claim by finding the total fee allocation made
        // to this pool and reducing it by the cached internal total fee allocation.
        uint256 newTotalFeeAllocation = ManagerFeeEscrow.totalPoolFees(poolId);
        creatorAvailableClaim_ = getCreatorFee(newTotalFeeAllocation - _totalFeeAllocation[poolId]);

        // Update the cached total fee allocation
        _totalFeeAllocation[poolId] = newTotalFeeAllocation;

        // If we have nothing available to claim, exit early
        if (creatorAvailableClaim_ == 0) {
            return 0;
        }

        // Increase the total amount that the creator has claimed
        creatorTotalClaimed[msg.sender] += creatorAvailableClaim_;
        tokenTotalClaimed[address(_rexpumpToken.rexpump)][_rexpumpToken.tokenId] += creatorAvailableClaim_;
    }

    /**
     * Calculates the protocol fee that will be taken from the amount passed in.
     *
     * @param _amount The amount to calculate the protocol fee from
     *
     * @return creatorFee_ The creator fee to be taken from the amount
     */
    function getCreatorFee(uint256 _amount) public view returns (uint256 creatorFee_) {
        // If the creator has no share, then we can exit early
        if (creatorShare == 0) {
            return 0;
        }

        return (_amount * creatorShare + MAX_CREATOR_SHARE - 1) / MAX_CREATOR_SHARE;
    }

    /**
     * Maps a RexPumpToken to a PoolId.
     *
     * @param _rexpumpToken The RexPumpToken to lookup
     *
     * @return poolId_ The corresponding PoolId
     */
    function getPoolId(ITreasuryManager.RexPumpToken memory _rexpumpToken) public view returns (PoolId poolId_) {
        // Find our internalId. If this cannot be found then we revert as it's an unknown token
        uint256 internalId = rexpumpTokenInternalIds[address(_rexpumpToken.rexpump)][_rexpumpToken.tokenId];
        if (internalId == 0) {
            revert UnknownPoolId();
        }

        poolId_ = tokenPoolId[internalId];
    }

}
