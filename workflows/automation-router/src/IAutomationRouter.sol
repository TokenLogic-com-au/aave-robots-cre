// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.0;

import {IReceiver} from 'aave-cre/IReceiver.sol';

/// @title IAutomationRouter
/// @author TokenLogic
/// @notice Defines the behaviour of the AutomationRouter, which receives the Chainlink CRE reports
/// of privileged jobs and passes the payload of each report to the executor of its route.
/// @dev A report is `abi.encode(bytes32 routeId, uint64 chainSelector, uint40 slotTimestamp,
/// bytes payload)`. A delivery that reverts does not record its slot timestamp, so the same report
/// can be delivered again until a newer one is executed or the max report age of its route passes.
interface IAutomationRouter is IReceiver {
  /// @notice The configuration and state of a route.
  /// @param workflowId The id of the CRE workflow allowed to use the route.
  /// @param workflowOwner The address of the owner of the workflow in the CRE WorkflowRegistry.
  /// @param workflowName The name of the workflow as encoded in the report metadata: the first 10
  /// characters of the hex-encoded sha256 hash of the name.
  /// @param executor The address of the executor that receives the payload of the reports.
  /// @param lastSlotTimestamp The slot timestamp of the last report executed, in seconds. The
  /// timestamp of the block the route was set in until a report is executed.
  /// @param maxReportAge The maximum time between the slot timestamp of a report and its
  /// execution, in seconds.
  /// @param paused True if the route is paused, false if not.
  struct Route {
    bytes32 workflowId;
    address workflowOwner;
    bytes10 workflowName;
    address executor;
    uint40 lastSlotTimestamp;
    uint40 maxReportAge;
    bool paused;
  }

  /// @notice Emitted when a route is set.
  /// @param routeId The id of the route.
  /// @param workflowId The id of the CRE workflow allowed to use the route.
  /// @param workflowOwner The address of the owner of the workflow in the CRE WorkflowRegistry.
  /// @param workflowName The name of the workflow as encoded in the report metadata: the first 10
  /// characters of the hex-encoded sha256 hash of the name.
  /// @param executor The address of the executor that receives the payload of the reports.
  /// @param maxReportAge The maximum time between the slot timestamp of a report and its
  /// execution, in seconds.
  event RouteSet(
    bytes32 indexed routeId,
    bytes32 workflowId,
    address workflowOwner,
    bytes10 workflowName,
    address indexed executor,
    uint40 maxReportAge
  );

  /// @notice Emitted when a route is removed.
  /// @param routeId The id of the route.
  event RouteRemoved(bytes32 indexed routeId);

  /// @notice Emitted when the CRE forwarder is updated.
  /// @param forwarder The address of the new forwarder.
  event ForwarderSet(address indexed forwarder);

  /// @notice Emitted when a route is paused or unpaused.
  /// @param routeId The id of the route.
  /// @param paused True if the route is paused, false if not.
  event RoutePaused(bytes32 indexed routeId, bool paused);

  /// @notice Emitted when the router is paused or unpaused.
  /// @param paused True if the router is paused, false if not.
  event Paused(bool paused);

  /// @notice Emitted when a report is executed.
  /// @param routeId The id of the route.
  /// @param slotTimestamp The slot timestamp of the report, in seconds.
  event ReportExecuted(bytes32 indexed routeId, uint40 slotTimestamp);

  /// @notice Thrown when the forwarder, the guardian or the workflow owner of a route is the zero
  /// address.
  error ZeroAddress();

  /// @notice Thrown when the chain selector of the router is zero.
  error ZeroChainSelector();

  /// @notice Thrown when the id of a route is zero.
  error InvalidRouteId();

  /// @notice Thrown when the workflow id of a route is zero.
  error InvalidWorkflowId();

  /// @notice Thrown when the workflow name of a route is zero.
  error InvalidWorkflowName();

  /// @notice Thrown when the max report age of a route is zero.
  error InvalidMaxReportAge();

  /// @notice Thrown when the forwarder is already the CRE forwarder of the router.
  error ForwarderAlreadySet();

  /// @notice Thrown when the route is already set.
  error RouteAlreadySet();

  /// @notice Thrown when the executor is not a contract or its router is not this contract.
  error InvalidExecutor();

  /// @notice Thrown when the router is already in the requested pause state.
  error RouterStateUnchanged();

  /// @notice Thrown when the route is already in the requested pause state.
  error RouteStateUnchanged();

  /// @notice Thrown when the caller of `onReport` is not the CRE forwarder.
  error InvalidForwarder();

  /// @notice Thrown when the router is paused.
  error RouterIsPaused();

  /// @notice Thrown when the route does not exist.
  /// @param routeId The id of the route.
  error UnknownRoute(bytes32 routeId);

  /// @notice Thrown when the route is paused.
  /// @param routeId The id of the route.
  error RouteIsPaused(bytes32 routeId);

  /// @notice Thrown when the report metadata is too short to contain the workflow id, the
  /// workflow name and the workflow owner.
  error InvalidMetadataLength();

  /// @notice Thrown when the workflow of the report is not the workflow of the route.
  /// @param routeId The id of the route.
  /// @param workflowId The id of the workflow of the report.
  /// @param workflowName The name of the workflow of the report.
  /// @param workflowOwner The address of the owner of the workflow of the report.
  error InvalidWorkflow(
    bytes32 routeId,
    bytes32 workflowId,
    bytes10 workflowName,
    address workflowOwner
  );

  /// @notice Thrown when the chain selector of the report is not the chain selector of the router.
  error InvalidChainSelector();

  /// @notice Thrown when the slot timestamp of the report is not greater than the slot timestamp
  /// of the last report executed on the route.
  /// @param routeId The id of the route.
  /// @param slotTimestamp The slot timestamp of the report, in seconds.
  /// @param lastSlotTimestamp The slot timestamp of the last report executed, in seconds.
  error StaleReport(bytes32 routeId, uint40 slotTimestamp, uint40 lastSlotTimestamp);

  /// @notice Thrown when the slot timestamp of the report is ahead of the block timestamp by more
  /// than the max slot drift.
  /// @param routeId The id of the route.
  /// @param slotTimestamp The slot timestamp of the report, in seconds.
  error FutureReport(bytes32 routeId, uint40 slotTimestamp);

  /// @notice Thrown when the age of the report is greater than the max report age of the route.
  /// @param routeId The id of the route.
  /// @param slotTimestamp The slot timestamp of the report, in seconds.
  /// @param maxReportAge The max report age of the route, in seconds.
  error ExpiredReport(bytes32 routeId, uint40 slotTimestamp, uint40 maxReportAge);

  /// @notice Sets a new route.
  /// @dev Only callable by the owner. The route must not be set: to change a route, remove it and
  /// set it again. The executor must be a contract whose router is this contract. The route starts
  /// unpaused and only accepts reports whose slot timestamp is greater than the timestamp of the
  /// block it is set in, so reports signed before that cannot be executed.
  /// @param routeId The id of the route.
  /// @param workflowId The id of the CRE workflow allowed to use the route.
  /// @param workflowOwner The address of the owner of the workflow in the CRE WorkflowRegistry.
  /// @param workflowName The name of the workflow as encoded in the report metadata: the first 10
  /// characters of the hex-encoded sha256 hash of the name.
  /// @param executor The address of the executor that receives the payload of the reports.
  /// @param maxReportAge The maximum time between the slot timestamp of a report and its
  /// execution, in seconds.
  function setRoute(
    bytes32 routeId,
    bytes32 workflowId,
    address workflowOwner,
    bytes10 workflowName,
    address executor,
    uint40 maxReportAge
  ) external;

  /// @notice Removes a route.
  /// @dev Only callable by the owner.
  /// @param routeId The id of the route.
  function removeRoute(bytes32 routeId) external;

  /// @notice Updates the CRE forwarder.
  /// @dev Only callable by the owner. The forwarder must not be the current one.
  /// @param newForwarder The address of the new forwarder.
  function setForwarder(address newForwarder) external;

  /// @notice Pauses a route.
  /// @dev Only callable by the owner or the guardian. Reports of a paused route are rejected.
  /// @param routeId The id of the route.
  function pauseRoute(bytes32 routeId) external;

  /// @notice Unpauses a route.
  /// @dev Only callable by the owner.
  /// @param routeId The id of the route.
  function unpauseRoute(bytes32 routeId) external;

  /// @notice Pauses the router.
  /// @dev Only callable by the owner or the guardian. Reports of every route are rejected while
  /// the router is paused.
  function pause() external;

  /// @notice Unpauses the router.
  /// @dev Only callable by the owner.
  function unpause() external;

  /// @notice Returns the configuration and state of a route.
  /// @param routeId The id of the route.
  /// @return The route, with every field zero if it does not exist.
  function getRoute(bytes32 routeId) external view returns (Route memory);

  /// @notice Returns the pause state of the router.
  /// @return True if the router is paused, false if not.
  function isPaused() external view returns (bool);

  /// @notice Returns the CRE forwarder.
  /// @return The address of the forwarder, the only caller `onReport` accepts.
  function forwarder() external view returns (address);

  /// @notice Returns the maximum time the slot timestamp of a report can be ahead of the block
  /// timestamp.
  /// @dev A report is estimated on a block that can be older than its slot timestamp.
  /// @return The max slot drift, in seconds.
  function MAX_SLOT_DRIFT() external view returns (uint256);

  /// @notice Returns the CRE chain selector of the chain the router is deployed on.
  /// @return The chain selector.
  function CHAIN_SELECTOR() external view returns (uint64);

  /// @notice Returns the Aave Collector, which receives the funds rescued from the router.
  /// @return The address of the Collector.
  function COLLECTOR() external view returns (address);
}
