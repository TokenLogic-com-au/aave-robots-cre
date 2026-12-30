// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.0;

import {IExecutorBase} from 'aave-cre/IExecutorBase.sol';

/// @title ISGhoTopUpExecutor
/// @author TokenLogic
/// @notice Defines the behaviour of the SGhoTopUpExecutor, the executor of the `sgho-top-up` route,
/// which tops sGHO up with Collector funds through the sGhoSteward.
/// @dev The payload of a report is ignored: `execute` funds the top-up returned by `getTopUp` at
/// execution.
interface ISGhoTopUpExecutor is IExecutorBase {
  /// @notice Emitted when the buffer days are set.
  /// @param bufferDays The number of days of yield sGHO is topped up with.
  event BufferDaysSet(uint256 bufferDays);

  /// @notice Emitted when the min buffer days are set.
  /// @param minBufferDays The number of days of yield below which sGHO is topped up early.
  event MinBufferDaysSet(uint256 minBufferDays);

  /// @notice Emitted when the funding interval is set.
  /// @param fundingInterval The time between top-ups, in seconds.
  event FundingIntervalSet(uint256 fundingInterval);

  /// @notice Emitted when the floor of a source is set.
  /// @param source The address of the source.
  /// @param floor The amount of GHO left in the Collector.
  event CollectorFloorSet(address indexed source, uint256 floor);

  /// @notice Thrown when the buffer days are not greater than the min buffer days or are greater
  /// than `MAX_BUFFER_DAYS`.
  error InvalidBufferDays();

  /// @notice Thrown when the min buffer days are zero or are not less than the buffer days.
  error InvalidMinBufferDays();

  /// @notice Thrown when the funding interval is less than `MIN_FUNDING_INTERVAL` or greater than
  /// `MAX_FUNDING_INTERVAL`.
  error InvalidFundingInterval();

  /// @notice Thrown when the buffer days are already the requested ones.
  error BufferDaysUnchanged();

  /// @notice Thrown when the min buffer days are already the requested ones.
  error MinBufferDaysUnchanged();

  /// @notice Thrown when the funding interval is already the requested one.
  error FundingIntervalUnchanged();

  /// @notice Thrown when the floor of the source is already the requested one.
  error CollectorFloorUnchanged();

  /// @notice Thrown when the funding aToken is not the GHO aToken of its pool, or when the funding
  /// vault is sGHO or is not a GHO vault, or when setting the floor of any other address.
  error InvalidFundingSource();

  /// @notice Thrown when no top-up is due at execution.
  error NoTopUpDue();

  /// @notice Thrown when no source of the Collector covers the top-up due at execution.
  error InsufficientFunds();

  /// @notice Sets the buffer days.
  /// @dev Only callable by the owner. They must be greater than the min buffer days, so that a
  /// top-up leaves sGHO above the level that triggers the next one, and at most `MAX_BUFFER_DAYS`.
  /// @param bufferDays The number of days of yield sGHO is topped up with.
  function setBufferDays(uint256 bufferDays) external;

  /// @notice Sets the min buffer days.
  /// @dev Only callable by the owner. They must be greater than zero and less than the buffer days.
  /// @param minBufferDays The number of days of yield below which sGHO is topped up early.
  function setMinBufferDays(uint256 minBufferDays) external;

  /// @notice Sets the funding interval.
  /// @dev Only callable by the owner. It must be between `MIN_FUNDING_INTERVAL` and
  /// `MAX_FUNDING_INTERVAL`.
  /// @param fundingInterval The time between top-ups, in seconds.
  function setFundingInterval(uint256 fundingInterval) external;

  /// @notice Sets the amount of a source that top-ups leave in the Collector.
  /// @dev Only callable by the owner. Every floor starts at zero. A floor above the balance of the
  /// Collector disables the source.
  /// @param source The address of the source: `GHO`, `FUNDING_A_TOKEN` or `FUNDING_VAULT`.
  /// @param floor The amount of GHO left in the Collector.
  function setCollectorFloor(address source, uint256 floor) external;

  /// @notice Returns the top-up due now and the source that covers it.
  /// @dev The amount is the GHO sGHO lacks to hold what it owes plus the buffer days of yield, up to
  /// the maximum funding amount of the steward. It is zero if sGHO is paused, if sGHO lacks
  /// nothing, if the minimum funding delay of the steward has not passed, or if less than the
  /// funding interval has passed since the last funding while sGHO holds at least the min buffer
  /// days of yield.
  /// @return amount The amount of GHO to fund sGHO with, zero if no top-up is due.
  /// @return source The address of the token taken from the Collector: GHO, the aToken or the
  /// vault. Zero if no top-up is due or if no source covers the amount.
  function getTopUp() external view returns (uint256 amount, address source);

  /// @notice Returns the yield sGHO is topped up with, on top of what it owes.
  /// @return The number of days of yield.
  function getBufferDays() external view returns (uint256);

  /// @notice Returns the yield below which sGHO is topped up without waiting for the funding
  /// interval.
  /// @return The number of days of yield.
  function getMinBufferDays() external view returns (uint256);

  /// @notice Returns the time after the last funding of the steward, by any funding manager, at
  /// which sGHO is topped up again.
  /// @return The funding interval, in seconds.
  function getFundingInterval() external view returns (uint256);

  /// @notice Returns the amount of a source that top-ups leave in the Collector.
  /// @param source The address of the source.
  /// @return The amount of GHO.
  function getCollectorFloor(address source) external view returns (uint256);

  /// @notice Returns the upper bound of the buffer days.
  /// @return The number of days of yield.
  function MAX_BUFFER_DAYS() external view returns (uint256);

  /// @notice Returns the lower bound of the funding interval.
  /// @return The funding interval, in seconds.
  function MIN_FUNDING_INTERVAL() external view returns (uint256);

  /// @notice Returns the upper bound of the funding interval.
  /// @return The funding interval, in seconds.
  function MAX_FUNDING_INTERVAL() external view returns (uint256);

  /// @notice Returns the sGhoSteward the executor funds sGHO through.
  /// @return The address of the steward.
  function STEWARD() external view returns (address);

  /// @notice Returns sGHO, as set on the steward.
  /// @return The address of sGHO.
  function SGHO() external view returns (address);

  /// @notice Returns GHO, as set on the steward.
  /// @return The address of GHO.
  function GHO() external view returns (address);

  /// @notice Returns the Collector that funds sGHO, as set on the steward.
  /// @return The address of the Collector.
  function COLLECTOR() external view returns (address);

  /// @notice Returns the Collector aToken used when its GHO does not cover a top-up.
  /// @return The address of the aToken.
  function FUNDING_A_TOKEN() external view returns (address);

  /// @notice Returns the Collector vault used when neither its GHO nor the aToken covers a top-up.
  /// @return The address of the vault.
  function FUNDING_VAULT() external view returns (address);
}
