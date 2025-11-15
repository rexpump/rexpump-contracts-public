// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import {Memecoin} from "@rexpump/Memecoin.sol";


contract MemecoinMock is Memecoin {
    function mint(address _to, uint256 _amount) public override {
        _mint(_to, _amount);
    }
}
