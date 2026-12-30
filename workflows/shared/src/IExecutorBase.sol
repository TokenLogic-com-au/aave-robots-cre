// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.0;

/// @title IExecutorBase
/// @author TokenLogic
/// @notice Defines the behaviour shared by the executor of every privileged job: it only accepts
/// payloads from the AutomationRouter.
/// @dev The router does not record the slot of a delivery that reverts, so the same payload can
/// be delivered again later: `execute` must be safe to run late.
interface IExecutorBase {
  /// @notice Thrown when a required address is the zero address.
  error ZeroAddress();

  /// @notice Thrown when the caller of `execute` is not the router.
  error InvalidRouter();

  /// @notice Executes the payload of a report.
  /// @dev Only callable by the router.
  /// @param payload The payload of the report, in the format the job defines.
  function execute(bytes calldata payload) external;

  /// @notice Returns the router allowed to call `execute`.
  /// @return The address of the router.
  function ROUTER() external view returns (address);
}
