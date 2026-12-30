// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import {IWorkflowsBase} from './IWorkflowsBase.sol';

/// @title IGasCappedWorkflowsBase
/// @author TokenLogic
/// @notice Interface of the robot base whose `checkUpkeep` reports no upkeep while a Chainlink gas
/// price feed is above a cap.
/// @dev Deployed without a feed, the robot is not capped. A stale feed answer is ignored, so the
/// robot is not capped until the feed updates.
interface IGasCappedWorkflowsBase is IWorkflowsBase {
  /// @notice Emitted at construction with the gas price feed.
  /// @param gasPriceOracle The address of the gas price feed, or the zero address if the robot is
  /// not gas capped.
  /// @param gasPriceMaxAge The time since its last update after which the feed answer is stale, in
  /// seconds.
  event GasPriceOracleSet(address indexed gasPriceOracle, uint256 gasPriceMaxAge);

  /// @notice Emitted when the maximum gas price is updated.
  /// @param maxGasPrice The new maximum gas price, in wei.
  event MaxGasPriceSet(uint256 maxGasPrice);

  /// @notice Thrown when setting a gas price cap on a robot deployed without a gas price feed.
  error GasPriceCapNotSupported();

  /// @notice Thrown when the maximum gas price of a capped robot is set to zero.
  error InvalidMaxGasPrice();

  /// @notice Thrown when a capped robot is deployed with a zero max feed age.
  error InvalidGasPriceMaxAge();

  /// @notice Thrown when the maximum gas price is set to its current value.
  error MaxGasPriceUnchanged();

  /// @notice Updates the gas price above which `checkUpkeep` reports no upkeep.
  /// @dev Only callable by the owner or the guardian, on a robot deployed with a gas price feed.
  /// @param maxGasPrice The new maximum gas price, in wei. Must be non-zero and differ from the
  /// current one.
  function setMaxGasPrice(uint256 maxGasPrice) external;

  /// @notice Returns the Chainlink gas price feed compared against the maximum gas price.
  /// @return The address of the feed, or the zero address if the robot is not gas capped.
  function GAS_PRICE_ORACLE() external view returns (address);

  /// @notice Returns the time since its last update after which the gas price feed answer is
  /// stale.
  /// @return The max age, in seconds, or zero if the robot is not gas capped.
  function GAS_PRICE_MAX_AGE() external view returns (uint256);

  /// @notice Returns the gas price above which `checkUpkeep` reports no upkeep.
  /// @return The maximum gas price, in wei.
  function getMaxGasPrice() external view returns (uint256);

  /// @notice Returns whether the gas price allows upkeeps.
  /// @return True if the robot is not gas capped, the feed answer is stale, or it is at or below
  /// the maximum gas price, false if not.
  function isGasPriceInRange() external view returns (bool);
}
