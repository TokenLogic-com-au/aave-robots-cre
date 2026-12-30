// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {ExecutorBase} from 'aave-cre/ExecutorBase.sol';

contract MockExecutor is ExecutorBase {
  event Executed(bytes payload);

  constructor(address router_) ExecutorBase(router_) {}

  function _execute(bytes calldata payload) internal override {
    emit Executed(payload);
  }
}
