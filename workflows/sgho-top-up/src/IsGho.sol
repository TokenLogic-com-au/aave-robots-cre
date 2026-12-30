// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.0;

/// @title IsGho
/// @notice The views of sGHO the executor uses.
/// @dev Subset of `IsGho` in gho-origin, with the ERC4626 and Pausable views it inherits.
/// https://github.com/aave-dao/gho-origin/blob/main/src/contracts/sgho/interfaces/IsGho.sol
interface IsGho {
  /// @notice Returns the amount of GHO sGHO owes its holders.
  /// @return The amount of GHO.
  function totalAssets() external view returns (uint256);

  /// @notice Returns the annual rate sGHO pays.
  /// @return The rate, in basis points.
  function targetRate() external view returns (uint16);

  /// @notice Returns the pause state of sGHO.
  /// @return True if sGHO is paused, false if not.
  function paused() external view returns (bool);
}
