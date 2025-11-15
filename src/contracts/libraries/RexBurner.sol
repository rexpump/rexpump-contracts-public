// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Ownable} from "@solady/auth/Ownable.sol";

import {INATIVE} from "@rexpump-interfaces/INATIVE.sol";


/**
 * Allows a burn to be specified and routes NATIVE through this single contract from
 * a range of managers and other sources.
 */
contract RexBurner is Ownable {

    event BurnerUpdated(address payable _burner);

    /// The address that will receive NATIVE to buy and burn $REX
    address public burner;

    /// The native NATIVE token used by RexPump
    INATIVE public immutable nativeToken;

    /**
     * Set our INATIVE contract and initialize the sender as the owner.
     *
     * @param _nativeToken The {INATIVE} contract address
     */
    constructor (address _nativeToken) {
        nativeToken = INATIVE(_nativeToken);
        _initializeOwner(msg.sender);
    }

    /**
     * Allows the contract owner to update the address that will receive the NATIVE tokens
     * to buy and burn $REX.
     *
     * @param _burner The new burner address
     */
    function setBurner(address payable _burner) public onlyOwner {
        burner = _burner;
        emit BurnerUpdated(_burner);
    }

    /**
     * Transfers a specified amount of NATIVE to the `burner`.
     *
     * @dev If there is no burner set, then we cannot safely transfer nativeToken. We instead hold
     * the nativeToken within this contract until one is set.
     *
     * @param _amount The amount of NATIVE to transfer
     */
    function buyAndBurn(uint256 _amount) public {
        // If no burner is set, then hold the nativeToken internally
        if (burner == address(0)) {
            nativeToken.transferFrom(msg.sender, address(this), _amount);
            return;
        }

        // Pull in the nativeToken tokens from the caller
        nativeToken.transferFrom(msg.sender, burner, _amount);

        // Additionally, if we have any nativeToken held in the contract, also transfer this to
        // the burner.
        nativeToken.transfer(burner, nativeToken.balanceOf(address(this)));
    }

    /**
     * Transfers the entire held balance of NATIVE the `burner`.
     */
    function buyAndBurnBalanceOfSelf() public {
        buyAndBurn(nativeToken.balanceOf(msg.sender));
    }

    /**
     * Automatically convert any ETH sent to the contract into NATIVE.
     */
    receive () external payable {
        nativeToken.deposit{value: msg.value}(0);
    }

}
