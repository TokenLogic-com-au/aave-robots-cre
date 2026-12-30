// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import {IExecutorBase} from 'aave-cre/IExecutorBase.sol';

/// @title ISGhoTopUpExecutor
/// @author TokenLogic
/// @notice Executor of the `sgho-top-up` route. Tops sGHO up to what it owes plus `BUFFER_DAYS`
/// of yield, every `FUNDING_INTERVAL` or as soon as it holds less than `MIN_BUFFER_DAYS` of
/// yield, from the Collector through the sGhoSteward, which it holds `FUNDING_MANAGER_ROLE` on.
/// @dev The workflow reads `checkUpkeep` at a finalized block and has the router pass its
/// payload, `abi.encode(FundingRequest)`, to `execute`.
interface ISGhoTopUpExecutor is IExecutorBase {
  /// @notice What the Collector pays sGHO with.
  enum FundingType {
    GHO,
    A_TOKEN,
    VAULT
  }

  /// @notice Whether sGHO can be topped up, or the first check that fails.
  enum Status {
    READY,
    PAUSED,
    NO_GAP,
    FUNDING_DISABLED,
    FUNDING_DELAY,
    NOT_DUE,
    INSUFFICIENT_FUNDS
  }

  /// @notice The payload `execute` takes.
  /// @param fundingType What the Collector pays with.
  /// @param fundingAddress The token taken from the Collector: GHO, the aToken or the vault.
  /// @param amount GHO to land in sGHO.
  struct FundingRequest {
    FundingType fundingType;
    address fundingAddress;
    uint256 amount;
  }

  /// @notice The top-up sGHO needs now and whether it can be funded.
  /// @param status `READY`, or the first check that fails.
  /// @param totalAssets GHO sGHO owes.
  /// @param ghoBalance GHO sGHO holds.
  /// @param targetRate sGHO annual rate, in basis points.
  /// @param buffer `BUFFER_DAYS` of yield at `targetRate`.
  /// @param gap `totalAssets + buffer - ghoBalance`, or zero.
  /// @param amount GHO to fund now: `gap`, up to `maxFundingAmount`.
  /// @param maxFundingAmount The steward's maximum per funding.
  /// @param lastFundingTimestamp The steward's last funding, by anyone.
  /// @param fundingType The source picked for `amount`, when `READY`.
  /// @param fundingAddress The token of that source, when `READY`.
  struct TopUp {
    Status status;
    uint256 totalAssets;
    uint256 ghoBalance;
    uint16 targetRate;
    uint256 buffer;
    uint256 gap;
    uint256 amount;
    uint256 maxFundingAmount;
    uint256 lastFundingTimestamp;
    FundingType fundingType;
    address fundingAddress;
  }

  /// @notice Thrown when `bufferDays` is not above `MIN_BUFFER_DAYS` or is above
  /// `MAX_BUFFER_DAYS`.
  error InvalidBufferDays(uint256 bufferDays);

  /// @notice Thrown when the request's funding address is not the configured one for its type.
  error InvalidFundingSource(FundingType fundingType, address fundingAddress);

  /// @notice Thrown when sGHO is paused at execution.
  error SGhoPaused();

  /// @notice Thrown when sGHO is no longer short of GHO at execution.
  error NoGap();

  /// @notice Thrown when sGHO is not due a top-up at execution.
  error NotDue();

  /// @notice The top-up sGHO needs now and the source that covers it.
  function getTopUp() external view returns (TopUp memory);

  /// @notice Whether sGHO can be topped up now and, if so, the payload for `execute`.
  /// @param checkData Unused.
  function checkUpkeep(
    bytes calldata checkData
  ) external view returns (bool upkeepNeeded, bytes memory payload);

  /// @notice The sGhoSteward funding sGHO.
  function STEWARD() external view returns (address);

  /// @notice sGHO, read from the steward.
  function SGHO() external view returns (address);

  /// @notice GHO, read from the steward.
  function GHO() external view returns (address);

  /// @notice The Collector funding sGHO, read from the steward.
  function COLLECTOR() external view returns (address);

  /// @notice Days of yield sGHO is topped up with.
  function BUFFER_DAYS() external view returns (uint256);

  /// @notice The Collector aToken tried after plain GHO, or zero.
  function FUNDING_A_TOKEN() external view returns (address);

  /// @notice The Collector vault tried after the aToken, or zero.
  function FUNDING_VAULT() external view returns (address);

  /// @notice Days of yield below which sGHO is topped up without waiting for `FUNDING_INTERVAL`.
  function MIN_BUFFER_DAYS() external view returns (uint256);

  /// @notice Time after the steward's last funding, by anyone, at which sGHO is topped up again.
  function FUNDING_INTERVAL() external view returns (uint256);

  /// @notice Upper bound of `BUFFER_DAYS`.
  function MAX_BUFFER_DAYS() external view returns (uint256);
}
