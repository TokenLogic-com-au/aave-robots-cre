// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import {IAaveCREReceiver} from './IAaveCREReceiver.sol';

/// @title IWorkflowsBase
/// @author TokenLogic
/// @notice Interface of the base contract of the Aave CRE robots the forwarder calls directly, with
/// a global automation pause.
/// @dev While the automation is paused `checkUpkeep` reports no upkeep and `onReport` reverts.
interface IWorkflowsBase is IAaveCREReceiver {
  /// @notice Emitted when the automation is paused or unpaused.
  /// @param paused True if the automation is paused, false if not.
  event AutomationPaused(bool paused);

  /// @notice Thrown when `onReport` is called while the automation is paused.
  error AutomationIsPaused();

  /// @notice Thrown when the automation is already in the requested pause state.
  error AutomationStateUnchanged();

  /// @notice Pauses the automation.
  /// @dev Only callable by the owner or the guardian.
  function pauseAutomation() external;

  /// @notice Unpauses the automation.
  /// @dev Only callable by the owner.
  function unpauseAutomation() external;

  /// @notice Returns the pause state of the automation.
  /// @return True if the automation is paused, false if not.
  function isAutomationPaused() external view returns (bool);
}
