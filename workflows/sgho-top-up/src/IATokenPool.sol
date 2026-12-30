// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.0;

/// @title IATokenPool
/// @notice The view of an Aave V3 aToken the executor uses. The `IAToken` of aave-v3-origin does
/// not declare it.
interface IATokenPool {
  /// @notice Returns the Pool the aToken belongs to.
  /// @return The address of the Pool.
  function POOL() external view returns (address);
}
