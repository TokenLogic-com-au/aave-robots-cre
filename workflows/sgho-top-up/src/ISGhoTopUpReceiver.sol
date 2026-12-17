// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import {IWorkflowsBase} from 'aave-cre/IWorkflowsBase.sol';

/// @title ISGhoTopUpReceiver
/// @notice Robot that keeps sGHO holding what it owes plus `bufferDays` of yield, funding the gap
/// from the Collector through the sGhoSteward, which it holds `FUNDING_MANAGER_ROLE` on.
/// @dev `checkData` is `abi.encode(uint40 slotTimestamp)`, the cron slot of the run, and `report`
/// is `abi.encode(FundingReport)`. `onReport` only accepts the forwarder, with the expected
/// workflow id and author in the metadata, and recomputes the gap before funding.
interface ISGhoTopUpReceiver is IWorkflowsBase {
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
    FUNDING_DELAY,
    ABOVE_MAX_FUNDING,
    INSUFFICIENT_FUNDS
  }

  /// @notice The report the workflow signs.
  /// @param chainSelector CRE chain selector of the chain the report is for.
  /// @param slotTimestamp Cron slot that produced the report.
  /// @param fundingType What the Collector pays with.
  /// @param fundingAddress Token taken from the Collector: GHO, the aToken or the vault.
  /// @param amount GHO to land in sGHO.
  struct FundingReport {
    uint64 chainSelector;
    uint40 slotTimestamp;
    FundingType fundingType;
    address fundingAddress;
    uint256 amount;
  }

  /// @notice The top-up sGHO needs now and whether it can be funded.
  /// @param status `READY`, or the first check that fails.
  /// @param totalAssets GHO sGHO owes.
  /// @param ghoBalance GHO sGHO holds.
  /// @param targetRate sGHO annual rate, in basis points.
  /// @param buffer `bufferDays` of yield at `targetRate`.
  /// @param amount `totalAssets + buffer - ghoBalance`, or zero.
  /// @param fundingType Source picked for `amount`, when `READY`.
  /// @param fundingAddress Token of that source, when `READY`.
  struct TopUp {
    Status status;
    uint256 totalAssets;
    uint256 ghoBalance;
    uint16 targetRate;
    uint256 buffer;
    uint256 amount;
    FundingType fundingType;
    address fundingAddress;
  }

  /// @notice Emitted when the accepted workflow id changes.
  event ExpectedWorkflowIdSet(bytes32 workflowId);

  /// @notice Emitted when the accepted workflow owner changes.
  event ExpectedAuthorSet(address author);

  /// @notice Emitted when the days of yield kept in sGHO change.
  event BufferDaysSet(uint256 bufferDays);

  /// @notice Emitted when the minimum top-up changes.
  event MinTopUpAmountSet(uint256 minTopUpAmount);

  /// @notice Emitted when the Collector aToken and vault used after plain GHO change.
  event FundingSourcesSet(address aToken, address vault);

  /// @notice Thrown when a constructor or setter address is zero.
  error ZeroAddress();

  /// @notice Thrown when `onReport` is not called by the forwarder.
  error InvalidSender(address sender);

  /// @notice Thrown when the report's workflow id is not the expected one.
  error InvalidWorkflowId(bytes32 received, bytes32 expected);

  /// @notice Thrown when the report's workflow owner is not the expected one.
  error InvalidAuthor(address received, address expected);

  /// @notice Thrown when the report is for another chain.
  error InvalidChainSelector(uint64 chainSelector);

  /// @notice Thrown when the report's slot is not newer than the last accepted one.
  error StaleReport(uint40 slotTimestamp, uint40 lastSlotTimestamp);

  /// @notice Thrown when the report's funding address is not the configured one for its type.
  error InvalidFundingSource(FundingType fundingType, address fundingAddress);

  /// @notice Thrown when sGHO is paused at execution.
  error SGhoPaused();

  /// @notice Thrown when sGHO is no longer short of GHO at execution.
  error NoGap();

  /// @notice Thrown when `bufferDays` is above `MAX_BUFFER_DAYS`.
  error InvalidBufferDays(uint256 bufferDays);

  /// @notice Accept reports of one workflow id only. Owner only.
  function setExpectedWorkflowId(bytes32 workflowId) external;

  /// @notice Accept reports of workflows of one owner only. Owner only.
  function setExpectedAuthor(address author) external;

  /// @notice Set the days of yield sGHO is topped up with, up to `MAX_BUFFER_DAYS`. Owner only.
  function setBufferDays(uint256 bufferDays) external;

  /// @notice Set the amount a top-up must exceed. Owner only.
  function setMinTopUpAmount(uint256 minTopUpAmount) external;

  /// @notice Set the Collector aToken and vault tried, in that order, when the Collector's plain
  /// GHO does not cover a top-up. Zero disables a source. Owner only.
  function setFundingSources(address aToken, address vault) external;

  /// @notice The top-up sGHO needs now and the source that covers it.
  function getTopUp() external view returns (TopUp memory);

  /// @notice The CRE forwarder allowed to call `onReport`.
  function FORWARDER() external view returns (address);

  /// @notice The sGhoSteward funding sGHO.
  function STEWARD() external view returns (address);

  /// @notice sGHO, read from the steward.
  function SGHO() external view returns (address);

  /// @notice GHO, read from the steward.
  function GHO() external view returns (address);

  /// @notice The Collector funding sGHO, read from the steward.
  function COLLECTOR() external view returns (address);

  /// @notice CRE chain selector of this chain.
  function CHAIN_SELECTOR() external view returns (uint64);

  /// @notice Upper bound of `bufferDays`.
  function MAX_BUFFER_DAYS() external view returns (uint256);

  /// @notice The workflow id `onReport` accepts.
  function expectedWorkflowId() external view returns (bytes32);

  /// @notice The workflow owner `onReport` accepts.
  function expectedAuthor() external view returns (address);

  /// @notice Days of yield sGHO is topped up with.
  function bufferDays() external view returns (uint256);

  /// @notice Amount a top-up must exceed.
  function minTopUpAmount() external view returns (uint256);

  /// @notice Collector aToken tried after plain GHO, or zero.
  function fundingAToken() external view returns (address);

  /// @notice Collector vault tried after the aToken, or zero.
  function fundingVault() external view returns (address);

  /// @notice Cron slot of the last accepted report.
  function lastSlotTimestamp() external view returns (uint40);
}
