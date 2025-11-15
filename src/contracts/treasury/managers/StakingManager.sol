// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {SafeTransferLib} from "@solady/utils/SafeTransferLib.sol";

import {EnumerableSet} from "@openzeppelin/contracts/utils/structs/EnumerableSet.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {FixedPoint128} from "@uniswap/v4-core/src/libraries/FixedPoint128.sol";

import {FeeSplitManager} from "@rexpump/treasury/managers/FeeSplitManager.sol";


/**
 * Allows RexPump tokens to be locked inside a staking manager. The users can stake a defined ERC20
 * token and earn their share of ETH rewards from the memestreams.
 * 
 * The creator can specify the split % between themselves, the stakers and the creators.
 * 
 * The NFT and tokens are locked, based on the values set by the creator.
 */
contract StakingManager is FeeSplitManager {

    using EnumerableSet for EnumerableSet.UintSet;

    error InsufficientBalance();
    error InvalidStakeAmount();
    error InvalidStakingToken();
    error InvalidUnstakeAmount();
    error StakeLocked();

    event Claim(address _sender, uint256 _amount);
    event EscrowDurationExtended(address _rexpump, uint256 _tokenId, uint256 _newDuration);
    event ManagerInitialized(address _owner, InitializeParams _params);
    event Stake(address _sender, uint256 _amount, Position _position);
    event Unstake(address _sender, uint256 _amount, Position _position);

    /**
     * Parameters passed during manager initialization.
     * 
     * @member stakingToken The address of the token to be staked
     * @member minEscrowDuration The minimum duration that the creator's NFT is locked for
     * @member minStakeDuration The minimum duration that the user's tokens are locked for
     * @member creatorShare The share that a creator will earn from their token
     * @member ownerShare The share that the manager owner will earn from their token
     */
    struct InitializeParams {
        address stakingToken;
        uint256 minEscrowDuration;
        uint256 minStakeDuration;
        uint256 creatorShare;
        uint256 ownerShare;
    }

    /**
     * A struct that represents a user's position in the staking manager.
     * 
     * @member amount The amount of tokens staked
     * @member timelockedUntil The timestamp until which the stake is locked
     * @member ethRewardsPerTokenSnapshotX128 The global ETH rewards per token snapshot,
     *         updated whenever a user stakes, unstakes or claims
     * @member ethOwed The pending ETH rewards for the user, before the last snapshot
     */
    struct Position {
        uint256 amount;
        uint256 timelockedUntil;
        uint256 ethRewardsPerTokenSnapshotX128;
        uint256 ethOwed;
    }

    /// The address of the token to be staked
    IERC20 public stakingToken;

    /// The minimum duration that the creator's NFT is locked for
    uint256 public minEscrowDuration;

    /// The minimum duration that the user's tokens are locked for
    uint256 public minStakeDuration;

    /// The total amount of ERC20 tokens deposited
    uint256 public totalDeposited;

    /// The global ETH rewards per token snapshot
    uint256 public globalEthRewardsPerTokenX128;

    /// Store the balance after last withdraw by the manager
    uint256 internal _lastWithdrawBalance;

    /// A mapping of user addresses to their position in the staking manager
    mapping (address user => Position position) public userPositions;

    /**
     * Sets up the contract with the initial required contract addresses.
     *
     * @param _treasuryManagerFactory The {TreasuryManagerFactory} that will launch this implementation
     * @param _feeEscrowRegistry The {FeeEscrowRegistry} that will be used to withdraw fees
     */
    constructor (address _treasuryManagerFactory, address _feeEscrowRegistry) FeeSplitManager(_treasuryManagerFactory, _feeEscrowRegistry) {
        // ..
    }

    /**
     * Registers the owner of the manager and sets the initial configurations.
     *
     * @param _owner Owner of the manager
     * @param _data Staking manager variables
     */
    function _initialize(address _owner, bytes calldata _data) internal override {
        // Unpack our initial manager settings
        (InitializeParams memory params) = abi.decode(_data, (InitializeParams));

        // Prevent the staking token from being a zero address
        if (params.stakingToken == address(0)) {
            revert InvalidStakingToken();
        }

        // Set our initial variables. We don't want to validate value ranges for
        // `minEscrowDuration` and `minStakeDuration` as we want to offer flexibility.
        stakingToken = IERC20(params.stakingToken);
        minEscrowDuration = params.minEscrowDuration;
        minStakeDuration = params.minStakeDuration;

        // Validate and set our creator share
        _setShares(params.creatorShare, params.ownerShare);

        // Emit an event that shows our initial data
        emit ManagerInitialized(_owner, params);
    }

    /**
     * Sets the staking status to active after a successful deposit.
     *
     * @param _rexpumpToken The token to deposit
     * @param _creator The creator of the token
     * @param _data Additional data for the deposit
     */
    function _deposit(RexPumpToken calldata _rexpumpToken, address _creator, bytes calldata _data) internal override {
        // Assign the token to the creator
        _setCreatorToken(_rexpumpToken, _creator, _data);

        // Set the timestamp for the escrow lock
        uint256 escrowDuration = block.timestamp + minEscrowDuration;
        tokenTimelock[address(_rexpumpToken.rexpump)][_rexpumpToken.tokenId] = escrowDuration;

        // Emit our escrow duration extended event
        emit EscrowDurationExtended(
            address(_rexpumpToken.rexpump),
            _rexpumpToken.tokenId,
            escrowDuration
        );
    }

    /**
     * Allows the creator to withdraw their NFT, once the escrow lock has passed.
     * 
     * @dev This function is only callable by the creator of the token.
     * 
     * @param _rexpumpToken The token to withdraw
     */
    function escrowWithdraw(RexPumpToken calldata _rexpumpToken) public {
        // Get the creator of the RexPump token and ensure they are the caller
        address tokenCreator = _onlyTokenCreator(_rexpumpToken);

        // Ensure that the token is either not timelocked (zero value) or the timelock has passed
        uint256 unlockedAt = tokenTimelock[address(_rexpumpToken.rexpump)][_rexpumpToken.tokenId];
        if (block.timestamp < unlockedAt) {
            revert TokenTimelocked(unlockedAt);
        }

        // Remove the timelock on the token
        delete tokenTimelock[address(_rexpumpToken.rexpump)][_rexpumpToken.tokenId];

        // Transfer the token to the recipient from the contract. If the token is not held by
        // this contract then this call will revert.
        _rexpumpToken.rexpump.transferFrom(address(this), tokenCreator, _rexpumpToken.tokenId);

        emit TreasuryReclaimed(address(_rexpumpToken.rexpump), _rexpumpToken.tokenId, tokenCreator, tokenCreator);
    }

    /**
     * Allows the creator to extend their escrow lock duration.
     * 
     * @dev This function is only callable by the creator of the token.
     * 
     * @param _rexpumpToken The token to extend the escrow lock for
     * @param _extendBy The amount of time to extend the escrow by
     */
    function extendEscrowDuration(RexPumpToken calldata _rexpumpToken, uint256 _extendBy) external {
        // Get the creator of the RexPump token and ensure they are the caller
        _onlyTokenCreator(_rexpumpToken);

        // Extend the escrow lock duration
        tokenTimelock[address(_rexpumpToken.rexpump)][_rexpumpToken.tokenId] += _extendBy;

        // Emit our escrow duration extended event
        emit EscrowDurationExtended(
            address(_rexpumpToken.rexpump),
            _rexpumpToken.tokenId,
            tokenTimelock[address(_rexpumpToken.rexpump)][_rexpumpToken.tokenId]
        );
    }

    /**
     * Allows a user to stake their tokens into the staking manager.
     * 
     * @param _amount The amount of tokens to stake
     */
    function stake(uint256 _amount) external nonReentrant {
        // Prevent a zero amount stake
        if (_amount == 0) {
            revert InvalidStakeAmount();
        }

        // Account for the fees owed to previous ERC20 staking users
        _withdrawFees();

        // Transfer the tokens from the `msg.sender` to the contract
        SafeTransferLib.safeTransferFrom(address(stakingToken), msg.sender, address(this), _amount);
        totalDeposited += _amount;

        // Update the user's position
        Position storage position = userPositions[msg.sender];

        // If the user has an existing position, calculate the ETH owed till now
        if (position.amount != 0) {
            position.ethOwed = _stakeRewardsBalance(msg.sender);
        }

        // Set rest of the position data
        position.amount += _amount;
        position.timelockedUntil = block.timestamp + minStakeDuration;
        position.ethRewardsPerTokenSnapshotX128 = globalEthRewardsPerTokenX128;

        // Emit our stake event
        emit Stake(msg.sender, _amount, position);
    }

    /**
     * Allows a user to unstake their tokens from the staking manager.
     * 
     * @dev Claims any pending ETH rewards before unstaking as well.
     * 
     * @dev Nonrentrant is enacted via the internally called`claim` function.
     * 
     * @param _amount The amount of tokens to unstake
     */
    function unstake(uint256 _amount) external {
        // Prevent a zero amount unstake
        if (_amount == 0) {
            revert InvalidUnstakeAmount();
        }

        // Get the user's position
        Position storage position = userPositions[msg.sender];

        // Ensure that the stake is not locked
        if (block.timestamp < position.timelockedUntil) revert StakeLocked();

        // Ensure that the user has enough balance
        if (_amount > position.amount) revert InsufficientBalance();

        // Claim any pending rewards for the caller
        claim();

        // Update the positions data
        position.amount -= _amount;
        totalDeposited -= _amount;

        // Transfer the tokens from the contract to the msg.sender
        SafeTransferLib.safeTransfer(address(stakingToken), msg.sender, _amount);

        // Emit our unstake event
        emit Unstake(msg.sender, _amount, position);
    }

    /**
     * Allows a user to claim their pending ETH rewards.
     *
     * @dev This bypasses the `FeeSplitManager` claim logic to implement it's own custom
     * claiming flow. This is because although the flow is relatively simple, it requires
     * some additional logic in the fee withdrawal.
     */
    function claim() public nonReentrant returns (uint256) {
        // Account for any fees owed to the sender and other depositors
        _withdrawFees();

        // Find the balances available to the caller
        (uint256 stakeBalance, uint256 creatorBalance, uint256 ownerBalance) = _balances(msg.sender);

        // Add the balances together to get the total ETH owed. If there is no ETH owed from any
        // source, then we can exit early.
        uint256 ethOwed = stakeBalance + creatorBalance + ownerBalance;
        if (ethOwed == 0) {
            return 0;
        }

        // If the user has ETH owed from staking, then we need to update their position data
        if (stakeBalance != 0) {
            // Update the user's position data to remove any pending ETH owed and update
            // their rewards per token snapshot.
            Position storage position = userPositions[msg.sender];
            position.ethOwed = 0;
            position.ethRewardsPerTokenSnapshotX128 = globalEthRewardsPerTokenX128;
        }

        // If the recipient has a creator balance to claim, then action the claim against their
        // tokens and then increase their allocation by the balance.
        if (creatorBalance != 0) {
            // Iterate over the tokens that the user created to register the claim
            for (uint256 i; i < _creatorTokens[msg.sender].length(); ++i) {
                _creatorClaim(internalIds[_creatorTokens[msg.sender].at(i)]);
            }
        }

        // If the recipient has an owner balance to claim, then action the claim against their
        // owner share and then increase their allocation by the balance.
        if (ownerBalance != 0) {
            _claimedOwnerFees += ownerBalance;
        }

        // Transfer the ETH to the user
        SafeTransferLib.safeTransferETH(msg.sender, ethOwed);

        // Emit our claim event
        emit Claim(msg.sender, ethOwed);

        return ethOwed;
    }

    /**
     * View the stake information for a user.
     * 
     * @param _user The address of the user to view the stake information for
     * 
     * @return amount_ The amount of tokens staked
     * @return timelockedUntil_ The timestamp until which the stake is locked
     * @return pendingETHRewards_ The pending ETH rewards for the user
     */
    function getUserStakeInfo(address _user) external view returns (
        uint256 amount_,
        uint256 timelockedUntil_,
        uint256 pendingETHRewards_
    ) {
        // Get the user's position
        Position memory position = userPositions[_user];
        (uint256 stakeBalance,,) = _balances(_user);

        // Return the user's position data
        return (position.amount, position.timelockedUntil, stakeBalance);
    }

    /**
     * Finds the ETH balance that is claimable by the `_recipient` from both staking fees and
     * creator fees.
     *
     * @param _recipient The account to find the balance of
     *
     * @return balance_ The amount of ETH available to claim by the `_recipient`
     */
    function balances(address _recipient) public view override returns (uint256 balance_) {
        // Get the total ETH owed to the user from their staked position
        (uint256 stakeBalance, uint256 creatorBalance, uint256 ownerBalance) = _balances(_recipient);
        balance_ = stakeBalance + creatorBalance + ownerBalance;
    }

    /**
     * Finds a breakdown of balances available to the recipient for both their share and also
     * the allocation from any tokens that they are the creator of.
     *
     * @param _recipient The account to find the balances of
     *
     * @return stakeBalance_ The balance available from the `recipientShare`
     * @return creatorBalance_ The balance available from creator fees
     * @return ownerBalance_ The balance available from owner fees
     */
    function _balances(address _recipient) internal view returns (uint256 stakeBalance_, uint256 creatorBalance_, uint256 ownerBalance_) {
        // Get the total ETH owed to the user from their staked position
        stakeBalance_ = _stakeRewardsBalance(_recipient);

        // We then need to check if the `_recipient` is the creator of any tokens, and if they
        // are then we need to find out the available amounts to claim.
        creatorBalance_ = pendingCreatorFees(_recipient);

        // We then need to check if the `_recipient` is the owner of the manager, and if they
        // are then we need to find out the available amounts to claim.
        if (_recipient == managerOwner) {
            ownerBalance_ = claimableOwnerFees();
        }
    }

    /**
     * Allows the contract to withdraw any pending ETH fees.
     * 
     * @dev This function is called before each operation: stake, unstake, and claim.
     */
    function _withdrawFees() internal {
        // Withdraw the fees for the manager. The amounts are captured inside of `creatorFees` and
        // `splitFees` from the {FeeSplitManager} contract.
        _withdrawAllFees(address(this), true);

        // Check if we have fees available, calculated in our `receive` function
        uint256 _managerFees = managerFees();
        uint256 availableFees = _managerFees - _lastWithdrawBalance;

        // Early return if there are no fees to distribute
        if (availableFees == 0) {
            return;
        }

        // Update the last claimed amount
        _lastWithdrawBalance = _managerFees;

        // If there were no staked ERC20 token deposits, all fees go to the creator(s) so we don't
        // need to update our `globalEthRewardsPerTokenX128` value.
        if (totalDeposited == 0) {
            return;
        }

        // Update the global ETH rewards per token snapshot, after deducting the creator's share
        globalEthRewardsPerTokenX128 += FullMath.mulDiv(availableFees, FixedPoint128.Q128, totalDeposited);
    }

    /**
     * Calculates the stake rewards available for a user, based on their position and the global ETH rewards per
     * token snapshot.
     * 
     * @param _recipient The address of the user to calculate the stake rewards for
     *
     * @return The total stake rewards available to the user
     */
    function _stakeRewardsBalance(address _recipient) internal view returns (uint256) {
        // Get the user's position
        Position memory position = userPositions[_recipient];

        // Calculate the latest global ETH rewards per token snapshot
        uint256 latestGlobalEthRewardsPerTokenX128 = globalEthRewardsPerTokenX128;
        if (totalDeposited != 0) {
            latestGlobalEthRewardsPerTokenX128 += FullMath.mulDiv(
                managerFees() - _lastWithdrawBalance,
                FixedPoint128.Q128,
                totalDeposited
            );
        }

        // Calculate the stake rewards available to the user based on pending rewards and their current ETH owed
        return FullMath.mulDiv(
            latestGlobalEthRewardsPerTokenX128 - position.ethRewardsPerTokenSnapshotX128,
            position.amount,
            FixedPoint128.Q128
        ) + position.ethOwed;
    }

    /**
     * Checks if the caller is the creator of the token.
     * 
     * @dev This function will revert if the caller is not the creator of the token.

     * @param _rexpumpToken The token to check the creator of
     * 
     * @return tokenCreator The address of the token creator
     */
    function _onlyTokenCreator(RexPumpToken calldata _rexpumpToken) internal view returns (address tokenCreator) {
        tokenCreator = creator[address(_rexpumpToken.rexpump)][_rexpumpToken.tokenId];
        if (msg.sender != tokenCreator) {
            revert InvalidCreatorAddress();
        }
    }

}