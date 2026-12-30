// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

/// @title IIdPausable
/// @author TokenLogic
/// @notice Interface to pause the automation of single numbered items (proposals, payloads) of a
/// robot.
/// @dev Every new item is automated without configuration.
interface IIdPausable {
  /// @notice Emitted when an item is paused or unpaused.
  /// @param id The id of the item.
  /// @param paused True if the item is paused, false if not.
  event IdPaused(uint256 indexed id, bool paused);

  /// @notice Thrown when an item is already in the requested pause state.
  /// @param id The id of the item.
  error IdStateUnchanged(uint256 id);

  /// @notice Pauses the automation of an item.
  /// @dev Only callable by the owner or the guardian.
  /// @param id The id of the item.
  function pauseId(uint256 id) external;

  /// @notice Unpauses the automation of an item.
  /// @dev Only callable by the owner.
  /// @param id The id of the item.
  function unpauseId(uint256 id) external;

  /// @notice Returns the pause state of an item.
  /// @param id The id of the item.
  /// @return True if the item is paused, false if not.
  function isIdPaused(uint256 id) external view returns (bool);
}
