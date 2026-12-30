// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {IExecutorBase} from './IExecutorBase.sol';

/// @title ExecutorBase
/// @author TokenLogic
/// @notice Base contract of every executor: only the AutomationRouter reaches the job.
/// @dev Executors implement `_execute`. The caller check is applied here rather than by each
/// executor so that none can forget it.
abstract contract ExecutorBase is IExecutorBase {
  /// @inheritdoc IExecutorBase
  address public immutable override ROUTER;

  /// @param router_ The address of the router allowed to call `execute`.
  constructor(address router_) {
    require(router_ != address(0), ZeroAddress());
    ROUTER = router_;
  }

  /// @inheritdoc IExecutorBase
  function execute(bytes calldata payload) external {
    require(msg.sender == ROUTER, InvalidRouter());
    _execute(payload);
  }

  /// @dev Executes the payload of a report. Only reached from the router.
  /// @param payload The payload of the report, in the format the job defines.
  function _execute(bytes calldata payload) internal virtual;
}
