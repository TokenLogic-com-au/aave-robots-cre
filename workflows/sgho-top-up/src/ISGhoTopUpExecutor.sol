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
  /// @notice The types of source the Collector funds sGHO from.
  /// @param GHO The GHO held by the Collector.
  /// @param A_TOKEN The GHO aToken held by the Collector, withdrawn from its pool.
  /// @param VAULT The shares of a GHO vault held by the Collector, withdrawn from the vault.
  enum FundingType {
    GHO,
    A_TOKEN,
    VAULT
  }

  /// @notice Thrown when the buffer days are not greater than `MIN_BUFFER_DAYS` or are greater
  /// than `MAX_BUFFER_DAYS`.
  error InvalidBufferDays();

  /// @notice Thrown when the funding aToken is not the GHO aToken of its pool, or when the funding
  /// vault is sGHO or is not a GHO vault.
  error InvalidFundingSource();

  /// @notice Thrown when no top-up is due at execution.
  error NoTopUpDue();

  /// @notice Thrown when no source of the Collector covers the top-up due at execution.
  error InsufficientFunds();

  /// @notice Returns the top-up due now and the source that covers it.
  /// @dev The amount is the GHO sGHO lacks to hold what it owes plus `BUFFER_DAYS` of yield, up to
  /// the maximum funding amount of the steward. It is zero if sGHO is paused, if sGHO lacks
  /// nothing, if the minimum funding delay of the steward has not passed, or if less than
  /// `FUNDING_INTERVAL` has passed since the last funding while sGHO holds at least
  /// `MIN_BUFFER_DAYS` of yield.
  /// @return amount The amount of GHO to fund sGHO with, zero if no top-up is due.
  /// @return fundingType The type of the source.
  /// @return source The address of the token taken from the Collector: GHO, the aToken or the
  /// vault. Zero if no top-up is due or if no source covers the amount.
  function getTopUp()
    external
    view
    returns (uint256 amount, FundingType fundingType, address source);

  /// @notice Returns the minimum yield sGHO holds before it is topped up without waiting for
  /// `FUNDING_INTERVAL`.
  /// @return The number of days of yield.
  function MIN_BUFFER_DAYS() external view returns (uint256);

  /// @notice Returns the upper bound of `BUFFER_DAYS`.
  /// @return The number of days of yield.
  function MAX_BUFFER_DAYS() external view returns (uint256);

  /// @notice Returns the time after the last funding of the steward, by any funding manager, at
  /// which sGHO is topped up again.
  /// @return The funding interval, in seconds.
  function FUNDING_INTERVAL() external view returns (uint256);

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

  /// @notice Returns the yield sGHO is topped up with, on top of what it owes.
  /// @return The number of days of yield.
  function BUFFER_DAYS() external view returns (uint256);

  /// @notice Returns the Collector aToken used when its GHO does not cover a top-up.
  /// @return The address of the aToken.
  function FUNDING_A_TOKEN() external view returns (address);

  /// @notice Returns the Collector vault used when neither its GHO nor the aToken covers a top-up.
  /// @return The address of the vault.
  function FUNDING_VAULT() external view returns (address);
}
