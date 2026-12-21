// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

/// @title IExecutor
/// @author Aave Labs
/// @notice A privileged job's executor. It holds the job's one permission and runs the payloads
/// the `AutomationRouter` passes on.
/// @dev The router does not consume a slot whose delivery reverted, so a payload can be retried
/// later; `execute` must be safe to run late.
interface IExecutor {
  /// @notice Run a job's payload. Only callable by the router.
  /// @param payload The job-defined request.
  function execute(bytes calldata payload) external;
}
