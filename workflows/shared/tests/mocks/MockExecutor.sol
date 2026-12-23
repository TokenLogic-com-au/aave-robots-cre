// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {ExecutorBase} from 'aave-cre/ExecutorBase.sol';

contract MockExecutor is ExecutorBase {
  event Executed(bytes payload);

  uint256 public calls;
  bytes public lastPayload;
  bool public reverts;

  constructor(address router_) ExecutorBase(router_) {}

  function setReverts(bool reverts_) external {
    reverts = reverts_;
  }

  function _execute(bytes calldata payload) internal override {
    require(!reverts, 'executor reverted');
    lastPayload = payload;
    calls++;
    emit Executed(payload);
  }
}
