// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {CustomRevert} from "@uniswap/v4-core/src/libraries/CustomRevert.sol";
import {Hooks, IHooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId} from "@uniswap/v4-core/src/types/PoolId.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";

import {PositionManager} from "@rexpump/PositionManager.sol";
import {TrustedSignerFeeCalculator} from "@rexpump/fees/TrustedSignerFeeCalculator.sol";
import {ProtocolRoles} from "@rexpump/libraries/ProtocolRoles.sol";

import {RexPumpTest} from "../RexPumpTest.sol";

contract TrustedSignerFeeCalculatorTest is RexPumpTest {

    /// Store the `tx.origin` we expect in tests
    address internal constant TX_ORIGIN = 0x1804c8AB1F12E6bbf3894d4083f33e07309d1f38;

    /// Store a memecoin address that we can test with. This will need to be rexpumped during
    /// the flow so that we can test against a valid PoolKey.
    address internal memecoin;
    address internal memecoin2;

    /// The fee calculator we will be testing
    TrustedSignerFeeCalculator feeCalculator;

    /// The PoolKey we will be swapping against
    PoolKey internal poolKey;
    PoolKey internal secondPoolKey;

    /// The signer we will be using
    address internal signer;
    uint256 internal signerPrivateKey;

    function setUp() public {
        _deployPlatform();

        feeCalculator = new TrustedSignerFeeCalculator(address(nativeToken));
        feeCalculator.grantRole(ProtocolRoles.POSITION_MANAGER, address(positionManager));

        positionManager.setFairLaunchFeeCalculator(feeCalculator);

        // The signer we will be using
        (signer, signerPrivateKey) = makeAddrAndKey("signer");

        // Provide our user with enough NATIVE to make our swaps. We also need ETH as our premine wraps
        // it into nativeToken internally.
        deal(address(this), 1000e27 ether);
        deal(address(nativeToken), address(this), 1000e27 ether);
        nativeToken.approve(address(poolSwap), type(uint256).max);

        // {PoolManager} must have some initial nativeToken balance to serve `take()` requests in our hook
        deal(address(nativeToken), address(poolManager), 1000e27 ether);
    }

    /**
     * We need to test that we can add multiple trusted signers and that they can be verified.
     */
    function test_CanAddTrustedSigner() public {
        // Confirm that we cannot add a zero address signer
        vm.expectRevert(abi.encodeWithSelector(TrustedSignerFeeCalculator.InvalidSigner.selector, address(0)));
        feeCalculator.addTrustedSigner(address(0));

        // Confirm that the signer is not already in the list
        assertFalse(feeCalculator.isTrustedSigner(address(1)));

        // Confirm that we can add a valid signer
        vm.expectEmit();
        emit TrustedSignerFeeCalculator.TrustedSignerUpdated(address(1), true);
        feeCalculator.addTrustedSigner(address(1));

        // Confirm that the signer is now in the list
        assertTrue(feeCalculator.isTrustedSigner(address(1)));

        // Confirm that we cannot add the same signer again
        vm.expectRevert(abi.encodeWithSelector(TrustedSignerFeeCalculator.SignerAlreadyAdded.selector, address(1)));
        feeCalculator.addTrustedSigner(address(1));

        // Confirm that we can add a different signer
        vm.expectEmit();
        emit TrustedSignerFeeCalculator.TrustedSignerUpdated(address(2), true);
        feeCalculator.addTrustedSigner(address(2));

        // Confirm that the signer is now in the list
        assertTrue(feeCalculator.isTrustedSigner(address(2)));
    }

    /**
     * We need to test that we can remove trusted signers and that they can no longer be verified.
     */
    function test_CanRemoveTrustedSigner() public {
        // Confirm that we cannot remove a signer that is not in the list
        vm.expectRevert(abi.encodeWithSelector(TrustedSignerFeeCalculator.SignerDoesNotExist.selector, address(1)));
        feeCalculator.removeTrustedSigner(address(1));

        // Confirm that we can add a signer
        feeCalculator.addTrustedSigner(address(1));
        assertTrue(feeCalculator.isTrustedSigner(address(1)));

        // Confirm that we can remove the signer
        vm.expectEmit();
        emit TrustedSignerFeeCalculator.TrustedSignerUpdated(address(1), false);
        feeCalculator.removeTrustedSigner(address(1));

        // Confirm that the signer is no longer in the list
        assertFalse(feeCalculator.isTrustedSigner(address(1)));
    }

    /**
     * We need to test that we can set a signer against a specific PoolKey.
     */
    function test_CanSetPoolKeySigner() public {
        // RexPump a memecoin
        (poolKey, memecoin) = _rexpumpToken(true, 0, 0);

        // Make sure that the signer is not already set
        (address _signer, bool enabled) = feeCalculator.trustedPoolKeySigner(poolKey.toId());
        assertEq(_signer, address(0));
        assertFalse(enabled);

        vm.expectEmit();
        emit TrustedSignerFeeCalculator.PoolKeySignerUpdated(poolKey.toId(), signer);

        // Set the signer
        feeCalculator.setTrustedPoolKeySigner(poolKey, signer);

        // Confirm that the signer is set
        (_signer, enabled) = feeCalculator.trustedPoolKeySigner(poolKey.toId());
        assertEq(_signer, signer);
        assertTrue(enabled);

        // Confirm that the signer is not a globally verified signer
        assertFalse(feeCalculator.isTrustedSigner(_signer));

        // Define our hookData that we will use for our swaps
        uint256 deadline = 1748952660;
        bytes memory signature = _generateSignature(TX_ORIGIN, poolKey.toId(), deadline, signerPrivateKey);
        bytes memory hookData = abi.encode(
            address(0),
            TrustedSignerFeeCalculator.SignedMessage({
                poolId: PoolId.unwrap(poolKey.toId()),
                deadline: deadline,
                signature: signature
            })
        );

        // RexPump a second memecoin that won't have the trusted signer
        (secondPoolKey, memecoin2) = _rexpumpToken(true, 0, 0);

        // Confirm that we cannot swap against a PoolKey that doesn't have the trusted signer
        // This now fails with InvalidPoolKey because the signature is for a different pool
        _expectWrappedErrorRevert(abi.encodeWithSelector(TrustedSignerFeeCalculator.InvalidPoolKey.selector));
        _trackSwap(secondPoolKey, 3 ether, hookData, TX_ORIGIN);
    }

    /**
     * We need to test that we cannot set a signer against a PoolKey if the caller is not the creator.
     */
    function test_CannotSetPoolKeySignerIfNotCreator() public {
        // RexPump a memecoin
        (poolKey, memecoin) = _rexpumpToken(true, 0, 0);

        // Prank a user that is not the creator
        vm.startPrank(address(1));

        // Confirm that we cannot set a signer if the caller is not the creator
        vm.expectRevert(UNAUTHORIZED);
        feeCalculator.setTrustedPoolKeySigner(poolKey, signer);

        vm.stopPrank();
    }

    /**
     * We need to test that we cannot set a signer against a PoolKey if the PoolKey is not using nativeToken.
     */
    function test_CannotSetPoolKeySignerIfNotFlethPoolKey() public {
        // RexPump a memecoin
        (poolKey, memecoin) = _rexpumpToken(true, 0, 0);

        // Modify the PoolKey to use a different currency
        poolKey.currency0 = Currency.wrap(address(3));

        // Confirm that we cannot set a signer against a PoolKey that doesn't use nativeToken
        vm.expectRevert(abi.encodeWithSelector(TrustedSignerFeeCalculator.InvalidPoolKey.selector));
        feeCalculator.setTrustedPoolKeySigner(poolKey, signer);
    }

    /**
     * Test that we can swap with a valid signer.
     */
    function test_CanSwapWithValidSigner() public {
        // RexPump a memecoin
        (poolKey, memecoin) = _rexpumpToken(true, 0, 0);

        feeCalculator.addTrustedSigner(signer);

        uint256 deadline = 1748952660;
        bytes memory signature = _generateSignature(TX_ORIGIN, poolKey.toId(), deadline, signerPrivateKey);

        bytes memory hookData = abi.encode(
            address(0),
            TrustedSignerFeeCalculator.SignedMessage({
                poolId: PoolId.unwrap(poolKey.toId()),
                deadline: deadline,
                signature: signature
            })
        );

        _trackSwap(poolKey, 3 ether, hookData, TX_ORIGIN);
    }

    /**
     * Test that we cannot swap with a used signature.
     */
    function test_CannotSwapWithUsedSignature() public {
        // RexPump a memecoin
        (poolKey, memecoin) = _rexpumpToken(true, 0, 0);

        feeCalculator.addTrustedSigner(signer);

        uint256 deadline = 1748952660;
        bytes memory signature = _generateSignature(TX_ORIGIN, poolKey.toId(), deadline, signerPrivateKey);

        bytes memory hookData = abi.encode(
            address(0),
            TrustedSignerFeeCalculator.SignedMessage({
                poolId: PoolId.unwrap(poolKey.toId()),
                deadline: deadline,
                signature: signature
            })
        );

        // Make our initial swap, which can pass fine
        _trackSwap(poolKey, 3 ether, hookData, TX_ORIGIN);

        // Try and make a second swap with the same signature, which should revert
        _expectWrappedErrorRevert(abi.encodeWithSelector(TrustedSignerFeeCalculator.SignatureAlreadyUsed.selector));
        _trackSwap(poolKey, 3 ether, hookData, TX_ORIGIN);
    }

    /**
     * Test that we cannot swap if the deadline has expired.
     */
    function test_CannotSwapIfDeadlineHasExpired() public {
        // RexPump a memecoin
        (poolKey, memecoin) = _rexpumpToken(true, 0, 0);

        feeCalculator.addTrustedSigner(signer);

        uint256 deadline = block.timestamp - 1;
        bytes memory signature = _generateSignature(TX_ORIGIN, poolKey.toId(), deadline, signerPrivateKey);

        bytes memory hookData = abi.encode(
            address(0),
            TrustedSignerFeeCalculator.SignedMessage({
                poolId: PoolId.unwrap(poolKey.toId()),
                deadline: deadline,
                signature: signature
            })
        );

        _expectWrappedErrorRevert(abi.encodeWithSelector(TrustedSignerFeeCalculator.DeadlineExpired.selector, deadline));
        _trackSwap(poolKey, 3 ether, hookData, TX_ORIGIN);
    }

    /**
     * Test that we cannot swap if the signer is invalid.
     */
    function test_CannotSwapWithInvalidSigner() public {
        // RexPump a memecoin
        (poolKey, memecoin) = _rexpumpToken(true, 0, 0);

        uint256 deadline = 1748952660;
        bytes memory signature = _generateSignature(TX_ORIGIN, poolKey.toId(), deadline, signerPrivateKey);

        bytes memory hookData = abi.encode(
            address(0),
            TrustedSignerFeeCalculator.SignedMessage({
                poolId: PoolId.unwrap(poolKey.toId()),
                deadline: deadline,
                signature: signature
            })
        );

        _expectWrappedErrorRevert(abi.encodeWithSelector(TrustedSignerFeeCalculator.InvalidSigner.selector, signer));
        _trackSwap(poolKey, 3 ether, hookData, TX_ORIGIN);
    }

    /**
     * We need to test that our swap fee is always the same as the base fee.
     */
    function test_CanDetermineSwapFee(uint256 _swapAmount, uint16 _baseFee) public view {
        assertEq(feeCalculator.determineSwapFee(poolKey, _getSwapParams(int256(_swapAmount)), _baseFee), _baseFee);
    }

    /**
     * Test that we can set fair launch settings for a PoolKey.
     */
    function test_CanSetRexPumpParamsDuringRexPump(bool _enabled, uint256 _walletCap, uint256 _txCap) public {
        // RexPump a memecoin
        (poolKey, memecoin) = _rexpumpToken(_enabled, _walletCap, _txCap);

        // Confirm that the fair launch settings are set
        (bool enabled, uint256 walletCap, uint256 txCap) = feeCalculator.fairLaunchSettings(poolKey.toId());
        assertEq(enabled, _enabled);
        assertEq(walletCap, _walletCap);
        assertEq(txCap, _txCap);
    }

    /**
     * Test that we cannot set fair launch settings if the caller is not the creator.
     */
    function test_CannotSetRexPumpParamsDirectly() public {
        // RexPump a memecoin
        (poolKey, memecoin) = _rexpumpToken(false, 0, 0);

        // Make up some fair launch settings
        TrustedSignerFeeCalculator.FairLaunchSettings memory settings = TrustedSignerFeeCalculator.FairLaunchSettings({
            enabled: true,
            walletCap: 10 ether,
            txCap: 5 ether
        });

        // Confirm that we cannot set fair launch settings if the caller is not the creator
        vm.expectRevert(TrustedSignerFeeCalculator.CallerNotPositionManager.selector);
        feeCalculator.setRexPumpParams(poolKey.toId(), abi.encode(settings));
    }

    /**
     * Test that wallet cap is enforced across multiple transactions.
     */
    function test_WalletCapEnforcedAcrossMultipleTransactions() public {
        // RexPump a memecoin
        (poolKey, memecoin) = _rexpumpToken(true, 5 ether, 0);

        feeCalculator.addTrustedSigner(signer);

        uint256 deadline = 1748952660;
        bytes memory signature = _generateSignature(TX_ORIGIN, poolKey.toId(), deadline, signerPrivateKey);

        bytes memory hookData = abi.encode(
            address(0),
            TrustedSignerFeeCalculator.SignedMessage({
                poolId: PoolId.unwrap(poolKey.toId()),
                deadline: deadline,
                signature: signature
            })
        );

        // First transaction: 3 ether (should succeed)
        _trackSwap(poolKey, 3 ether, hookData, TX_ORIGIN);

        // Verify the wallet purchased amount is updated correctly
        assertEq(feeCalculator.walletPurchasedAmount(poolKey.toId(), TX_ORIGIN), 3 ether);

        // Generate new signature for second transaction
        deadline = 1748952661;
        signature = _generateSignature(TX_ORIGIN, poolKey.toId(), deadline, signerPrivateKey);
        hookData = abi.encode(
            address(0),
            TrustedSignerFeeCalculator.SignedMessage({
                poolId: PoolId.unwrap(poolKey.toId()),
                deadline: deadline,
                signature: signature
            })
        );

        // Second transaction: 2 ether (should succeed, total: 5 ether)
        _trackSwap(poolKey, 2 ether, hookData, TX_ORIGIN);

        // Verify the wallet purchased amount is updated correctly
        assertEq(feeCalculator.walletPurchasedAmount(poolKey.toId(), TX_ORIGIN), 5 ether);

        // Generate new signature for third transaction
        deadline = 1748952662;
        signature = _generateSignature(TX_ORIGIN, poolKey.toId(), deadline, signerPrivateKey);
        hookData = abi.encode(
            address(0),
            TrustedSignerFeeCalculator.SignedMessage({
                poolId: PoolId.unwrap(poolKey.toId()),
                deadline: deadline,
                signature: signature
            })
        );

        // Third transaction: 1 ether (should fail, would exceed wallet cap of 5 ether: 5 + 1 = 6 > 5)
        _expectWrappedErrorRevert(abi.encodeWithSelector(TrustedSignerFeeCalculator.TransactionCapExceeded.selector, 1 ether, 0));
        _trackSwap(poolKey, 1 ether, hookData, TX_ORIGIN);

        // Verify the wallet purchased amount remains unchanged after failed transaction
        assertEq(feeCalculator.walletPurchasedAmount(poolKey.toId(), TX_ORIGIN), 5 ether);
    }

    /**
     * Test that transaction cap is enforced for individual transactions.
     */
    function test_TransactionCapEnforcedForIndividualTransactions() public {
        // RexPump a memecoin
        (poolKey, memecoin) = _rexpumpToken(true, 0, 2 ether);

        feeCalculator.addTrustedSigner(signer);

        uint256 deadline = 1748952660;
        bytes memory signature = _generateSignature(TX_ORIGIN, poolKey.toId(), deadline, signerPrivateKey);

        bytes memory hookData = abi.encode(
            address(0),
            TrustedSignerFeeCalculator.SignedMessage({
                poolId: PoolId.unwrap(poolKey.toId()),
                deadline: deadline,
                signature: signature
            })
        );

        // Transaction with 3 ether (should fail, exceeds tx cap of 2 ether)
        _expectWrappedErrorRevert(abi.encodeWithSelector(TrustedSignerFeeCalculator.TransactionCapExceeded.selector, 3 ether, 2 ether));
        _trackSwap(poolKey, 3 ether, hookData, TX_ORIGIN);
    }

    /**
     * Test that wallet cap can be bypassed with zero value.
     */
    function test_WalletCapBypassedWithZeroValue() public {
        // RexPump a memecoin
        (poolKey, memecoin) = _rexpumpToken(true, 0, 0);

        feeCalculator.addTrustedSigner(signer);

        uint256 deadline = 1748952660;
        bytes memory signature = _generateSignature(TX_ORIGIN, poolKey.toId(), deadline, signerPrivateKey);

        bytes memory hookData = abi.encode(
            address(0),
            TrustedSignerFeeCalculator.SignedMessage({
                poolId: PoolId.unwrap(poolKey.toId()),
                deadline: deadline,
                signature: signature
            })
        );

        // Should succeed even with large amounts since caps are set to 0
        _trackSwap(poolKey, 3 ether, hookData, TX_ORIGIN);

        // Verify the wallet purchased amount is still tracked even when caps are bypassed
        assertEq(feeCalculator.walletPurchasedAmount(poolKey.toId(), TX_ORIGIN), 3 ether);

        // Second transaction should also succeed
        deadline = 1748952661;
        signature = _generateSignature(TX_ORIGIN, poolKey.toId(), deadline, signerPrivateKey);
        hookData = abi.encode(
            address(0),
            TrustedSignerFeeCalculator.SignedMessage({
                poolId: PoolId.unwrap(poolKey.toId()),
                deadline: deadline,
                signature: signature
            })
        );
        _trackSwap(poolKey, 3 ether, hookData, TX_ORIGIN);

        // Verify the wallet purchased amount continues to accumulate
        assertEq(feeCalculator.walletPurchasedAmount(poolKey.toId(), TX_ORIGIN), 6 ether);
    }

    /**
     * Test that transaction cap can be bypassed with zero value.
     */
    function test_TransactionCapBypassedWithZeroValue() public {
        // RexPump a memecoin
        (poolKey, memecoin) = _rexpumpToken(true, 10 ether, 0);

        feeCalculator.addTrustedSigner(signer);

        uint256 deadline = 1748952660;
        bytes memory signature = _generateSignature(TX_ORIGIN, poolKey.toId(), deadline, signerPrivateKey);

        bytes memory hookData = abi.encode(
            address(0),
            TrustedSignerFeeCalculator.SignedMessage({
                poolId: PoolId.unwrap(poolKey.toId()),
                deadline: deadline,
                signature: signature
            })
        );

        // Should succeed even with large amounts since tx cap is set to 0
        _trackSwap(poolKey, 3 ether, hookData, TX_ORIGIN);
    }

    /**
     * Test that both wallet cap and transaction cap work together.
     */
    function test_WalletCapAndTransactionCapWorkTogether() public {
        // RexPump a memecoin
        (poolKey, memecoin) = _rexpumpToken(true, 10 ether, 3 ether);

        feeCalculator.addTrustedSigner(signer);

        uint256 deadline = 1748952660;
        bytes memory signature = _generateSignature(TX_ORIGIN, poolKey.toId(), deadline, signerPrivateKey);

        bytes memory hookData = abi.encode(
            address(0),
            TrustedSignerFeeCalculator.SignedMessage({
                poolId: PoolId.unwrap(poolKey.toId()),
                deadline: deadline,
                signature: signature
            })
        );

        // First transaction: 2 ether (should succeed)
        _trackSwap(poolKey, 2 ether, hookData, TX_ORIGIN);

        // Generate new signature for second transaction
        deadline = 1748952661;
        signature = _generateSignature(TX_ORIGIN, poolKey.toId(), deadline, signerPrivateKey);
        hookData = abi.encode(
            address(0),
            TrustedSignerFeeCalculator.SignedMessage({
                poolId: PoolId.unwrap(poolKey.toId()),
                deadline: deadline,
                signature: signature
            })
        );

        // Second transaction: 4 ether (should fail, exceeds tx cap of 3 ether)
        _expectWrappedErrorRevert(abi.encodeWithSelector(TrustedSignerFeeCalculator.TransactionCapExceeded.selector, 4 ether, 3 ether));
        _trackSwap(poolKey, 4 ether, hookData, TX_ORIGIN);
    }

    /**
     * Test that wallet cap is tracked per wallet address.
     */
    function test_WalletCapTrackedPerWalletAddress() public {
        // RexPump a memecoin
        (poolKey, memecoin) = _rexpumpToken(true, 5 ether, 0);

        feeCalculator.addTrustedSigner(signer);

        uint256 deadline = 1748952660;
        bytes memory signature = _generateSignature(TX_ORIGIN, poolKey.toId(), deadline, signerPrivateKey);

        bytes memory hookData = abi.encode(
            address(0),
            TrustedSignerFeeCalculator.SignedMessage({
                poolId: PoolId.unwrap(poolKey.toId()),
                deadline: deadline,
                signature: signature
            })
        );

        // First wallet: 3 ether (should succeed)
        _trackSwap(poolKey, 3 ether, hookData, TX_ORIGIN);

        // Verify the first wallet's purchased amount
        assertEq(feeCalculator.walletPurchasedAmount(poolKey.toId(), TX_ORIGIN), 3 ether);

        // Generate new signature for different wallet
        deadline = 1748952661;
        signature = _generateSignature(address(2), poolKey.toId(), deadline, signerPrivateKey);
        hookData = abi.encode(
            address(0),
            TrustedSignerFeeCalculator.SignedMessage({
                poolId: PoolId.unwrap(poolKey.toId()),
                deadline: deadline,
                signature: signature
            })
        );

        // Second wallet: 4 ether (should succeed, different wallet)
        _trackSwap(poolKey, 4 ether, hookData, address(2));

        // Verify the second wallet's purchased amount
        assertEq(feeCalculator.walletPurchasedAmount(poolKey.toId(), address(2)), 4 ether);

        // Generate new signature for first wallet
        deadline = 1748952662;
        signature = _generateSignature(TX_ORIGIN, poolKey.toId(), deadline, signerPrivateKey);
        hookData = abi.encode(
            address(0),
            TrustedSignerFeeCalculator.SignedMessage({
                poolId: PoolId.unwrap(poolKey.toId()),
                deadline: deadline,
                signature: signature
            })
        );

        // First wallet: 3 ether (should fail, would exceed wallet cap of 5 ether)
        _expectWrappedErrorRevert(abi.encodeWithSelector(TrustedSignerFeeCalculator.TransactionCapExceeded.selector, 3 ether, 2 ether));
        _trackSwap(poolKey, 3 ether, hookData, TX_ORIGIN);

        // Verify the first wallet's purchased amount remains unchanged after failed transaction
        assertEq(feeCalculator.walletPurchasedAmount(poolKey.toId(), TX_ORIGIN), 3 ether);

        // Verify the second wallet's purchased amount is unchanged
        assertEq(feeCalculator.walletPurchasedAmount(poolKey.toId(), address(2)), 4 ether);
    }

    /**
     * Test that fair launch settings work with pool key specific signers.
     */
    function test_FairLaunchSettingsWorkWithPoolKeySpecificSigners() public {
        // RexPump a memecoin
        (poolKey, memecoin) = _rexpumpToken(true, 5 ether, 2 ether);

        // Set a pool key specific signer
        feeCalculator.setTrustedPoolKeySigner(poolKey, signer);

        uint256 deadline = 1748952660;
        bytes memory signature = _generateSignature(TX_ORIGIN, poolKey.toId(), deadline, signerPrivateKey);

        bytes memory hookData = abi.encode(
            address(0),
            TrustedSignerFeeCalculator.SignedMessage({
                poolId: PoolId.unwrap(poolKey.toId()),
                deadline: deadline,
                signature: signature
            })
        );

        // Should succeed with valid signer and within caps
        _trackSwap(poolKey, 2 ether, hookData, TX_ORIGIN);

        // Generate new signature for second transaction
        deadline = 1748952661;
        signature = _generateSignature(TX_ORIGIN, poolKey.toId(), deadline, signerPrivateKey);
        hookData = abi.encode(
            address(0),
            TrustedSignerFeeCalculator.SignedMessage({
                poolId: PoolId.unwrap(poolKey.toId()),
                deadline: deadline,
                signature: signature
            })
        );

        // Should fail, exceeds tx cap
        _expectWrappedErrorRevert(abi.encodeWithSelector(TrustedSignerFeeCalculator.TransactionCapExceeded.selector, 3 ether, 2 ether));
        _trackSwap(poolKey, 3 ether, hookData, TX_ORIGIN);
    }

    /**
     * Test that wallet cap logic correctly prevents transactions that would exceed the cap.
     */
    function test_WalletCapLogicCorrectlyPreventsExceedingCap() public {
        // RexPump a memecoin
        (poolKey, memecoin) = _rexpumpToken(true, 5 ether, 0);

        feeCalculator.addTrustedSigner(signer);

        uint256 deadline = 1748952660;
        bytes memory signature = _generateSignature(TX_ORIGIN, poolKey.toId(), deadline, signerPrivateKey);

        bytes memory hookData = abi.encode(
            address(0),
            TrustedSignerFeeCalculator.SignedMessage({
                poolId: PoolId.unwrap(poolKey.toId()),
                deadline: deadline,
                signature: signature
            })
        );

        // First transaction: 3 ether (should succeed)
        _trackSwap(poolKey, 3 ether, hookData, TX_ORIGIN);

        // Verify the wallet purchased amount is updated correctly
        assertEq(feeCalculator.walletPurchasedAmount(poolKey.toId(), TX_ORIGIN), 3 ether);

        // Generate new signature for second transaction
        deadline = 1748952661;
        signature = _generateSignature(TX_ORIGIN, poolKey.toId(), deadline, signerPrivateKey);
        hookData = abi.encode(
            address(0),
            TrustedSignerFeeCalculator.SignedMessage({
                poolId: PoolId.unwrap(poolKey.toId()),
                deadline: deadline,
                signature: signature
            })
        );

        // Second transaction: 3 ether (should fail, would exceed wallet cap of 5 ether: 3 + 3 = 6 > 5)
        _expectWrappedErrorRevert(abi.encodeWithSelector(TrustedSignerFeeCalculator.TransactionCapExceeded.selector, 3 ether, 2 ether));
        _trackSwap(poolKey, 3 ether, hookData, TX_ORIGIN);

        // Verify the wallet purchased amount remains unchanged after failed transaction
        assertEq(feeCalculator.walletPurchasedAmount(poolKey.toId(), TX_ORIGIN), 3 ether);
    }

    /**
     * Test that wallet cap allows transactions up to the exact cap limit.
     */
    function test_WalletCapAllowsTransactionsUpToExactLimit() public {
        // RexPump a memecoin
        (poolKey, memecoin) = _rexpumpToken(true, 5 ether, 0);

        feeCalculator.addTrustedSigner(signer);

        uint256 deadline = 1748952660;
        bytes memory signature = _generateSignature(TX_ORIGIN, poolKey.toId(), deadline, signerPrivateKey);

        bytes memory hookData = abi.encode(
            address(0),
            TrustedSignerFeeCalculator.SignedMessage({
                poolId: PoolId.unwrap(poolKey.toId()),
                deadline: deadline,
                signature: signature
            })
        );

        // Confirm that we still have 5 ether available
        (bool hasCap, uint256 maxTokensOut) = feeCalculator.maxTokensOut(poolKey.toId(), TX_ORIGIN);
        assertEq(hasCap, true);
        assertEq(maxTokensOut, 5 ether);

        // First transaction: 3 ether (should succeed)
        _trackSwap(poolKey, 3 ether, hookData, TX_ORIGIN);

        // Verify the wallet purchased amount is updated correctly
        assertEq(feeCalculator.walletPurchasedAmount(poolKey.toId(), TX_ORIGIN), 3 ether);

        // Generate new signature for second transaction
        deadline = 1748952661;
        signature = _generateSignature(TX_ORIGIN, poolKey.toId(), deadline, signerPrivateKey);
        hookData = abi.encode(
            address(0),
            TrustedSignerFeeCalculator.SignedMessage({
                poolId: PoolId.unwrap(poolKey.toId()),
                deadline: deadline,
                signature: signature
            })
        );

        // Confirm that we still have tokens available
        (hasCap, maxTokensOut) = feeCalculator.maxTokensOut(poolKey.toId(), TX_ORIGIN);
        assertEq(hasCap, true);
        assertEq(maxTokensOut, 2 ether);

        // Second transaction: 2 ether (should succeed, exactly at wallet cap: 3 + 2 = 5)
        _trackSwap(poolKey, 2 ether, hookData, TX_ORIGIN);

        // Verify the wallet purchased amount is exactly at the cap
        assertEq(feeCalculator.walletPurchasedAmount(poolKey.toId(), TX_ORIGIN), 5 ether);

        // We should now have no allocation remaining
        (hasCap, maxTokensOut) = feeCalculator.maxTokensOut(poolKey.toId(), TX_ORIGIN);
        assertEq(hasCap, true);
        assertEq(maxTokensOut, 0);

        // Generate new signature for third transaction
        deadline = 1748952662;
        signature = _generateSignature(TX_ORIGIN, poolKey.toId(), deadline, signerPrivateKey);
        hookData = abi.encode(
            address(0),
            TrustedSignerFeeCalculator.SignedMessage({
                poolId: PoolId.unwrap(poolKey.toId()),
                deadline: deadline,
                signature: signature
            })
        );

        // Third transaction: 1 ether (should fail, would exceed wallet cap: 5 + 1 = 6 > 5)
        _expectWrappedErrorRevert(abi.encodeWithSelector(TrustedSignerFeeCalculator.TransactionCapExceeded.selector, 1 ether, 0));
        _trackSwap(poolKey, 1 ether, hookData, TX_ORIGIN);

        // Verify the wallet purchased amount remains unchanged after failed transaction
        assertEq(feeCalculator.walletPurchasedAmount(poolKey.toId(), TX_ORIGIN), 5 ether);
    }

    /**
     * Test that wallet purchased amounts are tracked separately for different pool keys.
     */
    function test_WalletPurchasedAmountTrackedSeparatelyPerPoolKey() public {
        // RexPump a memecoin
        (poolKey, memecoin) = _rexpumpToken(true, 10 ether, 0);

        feeCalculator.addTrustedSigner(signer);

        uint256 deadline = 1748952660;
        bytes memory signature = _generateSignature(TX_ORIGIN, poolKey.toId(), deadline, signerPrivateKey);

        bytes memory hookData = abi.encode(
            address(0),
            TrustedSignerFeeCalculator.SignedMessage({
                poolId: PoolId.unwrap(poolKey.toId()),
                deadline: deadline,
                signature: signature
            })
        );

        // First transaction on first pool key: 3 ether
        _trackSwap(poolKey, 3 ether, hookData, TX_ORIGIN);

        // Verify the wallet purchased amount for the first pool key
        assertEq(feeCalculator.walletPurchasedAmount(poolKey.toId(), TX_ORIGIN), 3 ether);

        // RexPump a memecoin
        (secondPoolKey, memecoin) = _rexpumpToken(true, 5 ether, 0);

        // Generate new signature for second pool key
        deadline = 1748952661;
        signature = _generateSignature(TX_ORIGIN, secondPoolKey.toId(), deadline, signerPrivateKey);
        hookData = abi.encode(
            address(0),
            TrustedSignerFeeCalculator.SignedMessage({
                poolId: PoolId.unwrap(secondPoolKey.toId()),
                deadline: deadline,
                signature: signature
            })
        );

        // First transaction on second pool key: 2 ether
        _trackSwap(secondPoolKey, 2 ether, hookData, TX_ORIGIN);

        // Verify the wallet purchased amounts are tracked separately
        assertEq(feeCalculator.walletPurchasedAmount(poolKey.toId(), TX_ORIGIN), 3 ether);
        assertEq(feeCalculator.walletPurchasedAmount(secondPoolKey.toId(), TX_ORIGIN), 2 ether);

        // Verify that a third wallet has zero amounts for both pool keys
        assertEq(feeCalculator.walletPurchasedAmount(poolKey.toId(), address(999)), 0);
        assertEq(feeCalculator.walletPurchasedAmount(secondPoolKey.toId(), address(999)), 0);
    }

    /**
     * Test that signatures are pool-specific and cannot be reused across different pools.
     */
    function test_SignaturesArePoolSpecific() public {
        // RexPump two memecoins
        (poolKey, memecoin) = _rexpumpToken(true, 0, 0);
        (secondPoolKey, memecoin2) = _rexpumpToken(true, 0, 0);

        feeCalculator.addTrustedSigner(signer);

        uint256 deadline = 1748952660;

        // Generate signature for the first pool
        bytes memory signature = _generateSignature(TX_ORIGIN, poolKey.toId(), deadline, signerPrivateKey);
        bytes memory hookData = abi.encode(
            address(0),
            TrustedSignerFeeCalculator.SignedMessage({
                poolId: PoolId.unwrap(poolKey.toId()),
                deadline: deadline,
                signature: signature
            })
        );

        // Should succeed for the first pool
        _trackSwap(poolKey, 3 ether, hookData, TX_ORIGIN);

        // Should fail for the second pool with the same signature (different poolId)
        _expectWrappedErrorRevert(abi.encodeWithSelector(TrustedSignerFeeCalculator.InvalidPoolKey.selector));
        _trackSwap(secondPoolKey, 3 ether, hookData, TX_ORIGIN);

        // Generate signature for the second pool
        signature = _generateSignature(TX_ORIGIN, secondPoolKey.toId(), deadline, signerPrivateKey);
        hookData = abi.encode(
            address(0),
            TrustedSignerFeeCalculator.SignedMessage({
                poolId: PoolId.unwrap(secondPoolKey.toId()),
                deadline: deadline,
                signature: signature
            })
        );

        // Should succeed for the second pool
        _trackSwap(secondPoolKey, 3 ether, hookData, TX_ORIGIN);
    }

    /**
     * Test that premine works with valid signature when trusted signer is enabled.
     */
    function test_CanPremineWithValidSignature() public {
        // Set a valid deadline
        uint256 deadline = 1748952660;

        // Add trusted signer
        feeCalculator.addTrustedSigner(signer);

        // Generate new signature for our premine transaction
        deadline = 1748952661;
        bytes memory signature = _generatePremineSignature(TX_ORIGIN, deadline, signerPrivateKey);
        bytes memory hookData = abi.encode(
            address(0),
            TrustedSignerFeeCalculator.PremineSignedMessage({
                deadline: deadline,
                signature: signature
            })
        );

        // RexPump a memecoin with premine and trusted signer enabled
        (poolKey, memecoin) = _rexpumpTokenWithPremine({
            _enabled: true,
            _walletCap: 0,
            _txCap: 0,
            _premineAmount: 0.001 ether,
            _premineSignature: hookData
        });
    }

    /**
     * Triggers a `trackSwap` call with the given hook data, amount and pool key.
     *
     * @param _poolKey The pool key to use for the swap
     * @param _amount The amount to swap
     * @param _hookData The hook data to track the swap with
     */
    function _trackSwap(PoolKey memory _poolKey, uint256 _amount, bytes memory _hookData, address _origin) internal {
        vm.startPrank(address(this), _origin);

        poolSwap.swap(
            _poolKey,
            IPoolManager.SwapParams({
                zeroForOne: true,
                amountSpecified: int256(_amount),
                sqrtPriceLimitX96: uint160(int160(TickMath.minUsableTick(_poolKey.tickSpacing)))
            }),
            _hookData
        );

        vm.stopPrank();
    }

    /**
     * Generates a signature for a given wallet, poolId, deadline and private key.
     *
     * @param _wallet The wallet to generate a signature for
     * @param _poolId The pool id that this signature is valid for
     * @param _deadline The deadline for the signature
     * @param _privateKey The private key to use to generate the signature
     *
     * @return signature_ The encoded signature
     */
    function _generateSignature(address _wallet, PoolId _poolId, uint256 _deadline, uint256 _privateKey) internal pure returns (bytes memory signature_) {
        bytes32 hash = keccak256(abi.encodePacked(_wallet, PoolId.unwrap(_poolId), _deadline));
        bytes32 message = keccak256(abi.encodePacked("\x19Ethereum Signed Message:\n32", hash));
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(_privateKey, message);
        signature_ = abi.encodePacked(r, s, v);
    }

    /**
     * Generates a premine signature for a given wallet, deadline and private key.
     *
     * @param _wallet The wallet to generate a signature for
     * @param _deadline The deadline for the signature
     * @param _privateKey The private key to use to generate the signature
     *
     * @return signature_ The encoded signature
     */
    function _generatePremineSignature(address _wallet, uint256 _deadline, uint256 _privateKey) internal pure returns (bytes memory signature_) {
        bytes32 hash = keccak256(abi.encodePacked(_wallet, _deadline));
        bytes32 message = keccak256(abi.encodePacked("\x19Ethereum Signed Message:\n32", hash));
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(_privateKey, message);
        signature_ = abi.encodePacked(r, s, v);
    }

    /**
     * RexPumps a memecoin with the given fair launch settings.
     *
     * @param _enabled Whether the fair launch settings are enabled
     * @param _walletCap The wallet cap for the fair launch
     * @param _txCap The transaction cap for the fair launch
     *
     * @return poolKey_ The PoolKey of the memecoin
     * @return memecoin_ The address of the memecoin
     */
    function _rexpumpToken(bool _enabled, uint256 _walletCap, uint256 _txCap) internal returns (PoolKey memory poolKey_, address memecoin_) {
        // RexPump a memecoin
        memecoin_ = positionManager.rexpump(
            PositionManager.RexPumpParams({
                name: "Token Name",
                symbol: "TOKEN",
                tokenUri: "https://rexpump.gg/",
                initialTokenFairLaunch: supplyShare(50),
                fairLaunchDuration: 30 minutes,
                premineAmount: 0,
                creator: address(this),
                creatorFeeAllocation: 0,
                rexpumpAt: 0,
                initialPriceParams: abi.encode(""),
                feeCalculatorParams: abi.encode(_enabled, _walletCap, _txCap)
            })
        );

        // Get the PoolKey from the memecoin address
        poolKey_ = positionManager.poolKey(memecoin_);

        // Move forward in time from the rexpump
        vm.warp(block.timestamp + 1);
    }

    /**
     * RexPumps a memecoin with the given fair launch settings and premine amount.
     *
     * @param _enabled Whether the fair launch settings are enabled
     * @param _walletCap The wallet cap for the fair launch
     * @param _txCap The transaction cap for the fair launch
     * @param _premineAmount The amount to premine
     * @param _premineSignature The signature for the premine
     *
     * @return poolKey_ The PoolKey of the memecoin
     * @return memecoin_ The address of the memecoin
     */
    function _rexpumpTokenWithPremine(
        bool _enabled,
        uint256 _walletCap,
        uint256 _txCap,
        uint256 _premineAmount,
        bytes memory _premineSignature
    ) internal returns (PoolKey memory poolKey_, address memecoin_) {
        // RexPump a memecoin
        (memecoin_,,) = rexpumpZap.rexpump{value: 1000e27}({
            _rexpumpParams: PositionManager.RexPumpParams({
                name: "Token Name",
                symbol: "TOKEN",
                tokenUri: "https://rexpump.gg/",
                initialTokenFairLaunch: supplyShare(50),
                fairLaunchDuration: 30 minutes,
                premineAmount: _premineAmount,
                creator: address(this),
                creatorFeeAllocation: 0,
                rexpumpAt: 0,
                initialPriceParams: abi.encode(""),
                feeCalculatorParams: abi.encode(_enabled, _walletCap, _txCap)
            }),
            _trustedFeeSigner: address(0),
            _premineSwapHookData: _premineSignature
        });

        // Get the PoolKey from the memecoin address
        poolKey_ = positionManager.poolKey(memecoin_);
    }

    function _expectWrappedErrorRevert(bytes memory _data) internal {
        vm.expectRevert(
            abi.encodeWithSelector(
                CustomRevert.WrappedError.selector,
                address(positionManager),
                IHooks.afterSwap.selector,
                _data,
                abi.encodeWithSelector(Hooks.HookCallFailed.selector)
            )
        );
    }

}
