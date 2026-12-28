// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {ExecutorBase} from 'aave-cre/ExecutorBase.sol';
import {IReceiver} from 'aave-cre/IReceiver.sol';

/// @dev Stands for both the forwarder and an executor of a router, and delivers a second report
/// to the router while it executes the first.
contract MockReentrantExecutor is ExecutorBase {
  bytes internal _metadata;
  bytes internal _secondReport;

  constructor(address router_) ExecutorBase(router_) {}

  function deliver(
    bytes calldata metadata,
    bytes calldata firstReport,
    bytes calldata secondReport
  ) external {
    _metadata = metadata;
    _secondReport = secondReport;
    IReceiver(ROUTER).onReport(metadata, firstReport);
  }

  function _execute(bytes calldata) internal override {
    IReceiver(ROUTER).onReport(_metadata, _secondReport);
  }
}
