// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {BeforeSwapDelta} from "@uniswap/v4-core/src/types/BeforeSwapDelta.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolId} from "@uniswap/v4-core/src/types/PoolId.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";

import {AnyPositionManager} from "@rexpump/AnyPositionManager.sol";
import {FeeExemptions} from "@rexpump/hooks/FeeExemptions.sol";

import {IFeeCalculator} from "@rexpump-interfaces/IFeeCalculator.sol";
import {IInitialPrice} from "@rexpump-interfaces/IInitialPrice.sol";


contract AnyPositionManagerMock is AnyPositionManager {

    constructor (ConstructorParams memory params) AnyPositionManager(params) {
        // ..
    }

    function depositFeesMock(PoolKey memory key, uint256 amount0, uint256 amount1) public {
        _depositFees(key, amount0, amount1);
    }

    function allocateFeesMock(PoolId _poolId, address _recipient, uint256 _amount) public {
        _allocateFees(_poolId, _recipient, _amount);
    }

    function distributeFeesMock(PoolKey memory _poolKey) public {
        _distributeFees(_poolKey);
    }

    function setPoolFees(PoolId _poolId, uint256 _amount0, uint256 _amount1) public {
        _poolFees[_poolId] = ClaimableFees(_amount0, _amount1);
    }

    function captureSwapFees(
        IPoolManager poolManager,
        PoolKey calldata key,
        IPoolManager.SwapParams calldata _params,
        Currency swapFeeCurrency,
        uint256 swapAmount,
        FeeExemptions.FeeExemption calldata swapFeeOverride
    ) public returns (
        uint256 swapFee_
    ) {
        return _captureSwapFees(poolManager, key, _params, IFeeCalculator(address(0)), swapFeeCurrency, swapAmount, swapFeeOverride);
    }

    function captureDelta(PoolKey memory /* _poolKey */, IPoolManager.SwapParams memory _params, BeforeSwapDelta _delta) public returns (int256 amount0_, int256 amount1_) {
        _captureDelta(_params, TS_FL_AMOUNT0, TS_FL_AMOUNT1, _delta);
        return (_tload(TS_FL_AMOUNT0), _tload(TS_FL_AMOUNT1));
    }

    function captureDeltaSwapFee(PoolKey memory /* _poolKey */, IPoolManager.SwapParams memory _params, uint256 _delta) public returns (int256 amount0_, int256 amount1_) {
        _captureDeltaSwapFee(_params, TS_FL_FEE0, TS_FL_FEE1, _delta);
        return (_tload(TS_FL_FEE0), _tload(TS_FL_FEE1));
    }

    function getNativeToken() public view returns (address) {
        return nativeToken;
    }

    function getInitialPrice() public view returns (IInitialPrice) {
        return initialPrice;
    }

    function getCreatorFee(PoolId _poolId) public view returns (uint256) {
        return creatorFee[_poolId];
    }

    function emitPoolStateUpdate(PoolId _poolId) public {
        _emitPoolStateUpdate(_poolId, "", "");
    }

}
