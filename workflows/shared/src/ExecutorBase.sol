// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {IExecutor} from './IExecutor.sol';
import {IExecutorBase} from './IExecutorBase.sol';

/// @title ExecutorBase
/// @author Aave Labs
/// @notice Base contract of every executor: only the `AutomationRouter` reaches the job.
/// @dev Executors implement `_execute`. The sender check is applied here rather than by each
/// executor so that none can forget it.
abstract contract ExecutorBase is IExecutorBase {
  /// @inheritdoc IExecutorBase
  address public immutable override ROUTER;

  /// @param router_ The router allowed to call `execute`.
  constructor(address router_) {
    require(router_ != address(0), ZeroAddress());
    ROUTER = router_;
  }

  /// @inheritdoc IExecutor
  function execute(bytes calldata payload) external {
    require(msg.sender == ROUTER, InvalidSender(msg.sender));
    _execute(payload);
  }

  /// @dev The job's `execute`, only reached from the router.
  function _execute(bytes calldata payload) internal virtual;
}
