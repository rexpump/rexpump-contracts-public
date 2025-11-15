// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;


interface INATIVE {

    function deposit(uint256 _amount) external payable;

    function withdraw(uint256 _amount) external;

    function allowance(address _owner, address _spender) external returns (uint256);

    function approve(address _spender, uint256 _amount) external returns (bool);

    function balanceOf(address _owner) external returns (uint256);

    function transfer(address _recipient, uint256 _amount) external returns (bool);

    function transferFrom(address _spender, address _recipient, uint256 _amount) external returns (bool);

}
