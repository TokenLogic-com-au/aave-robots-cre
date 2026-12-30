// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {OwnableWithGuardian} from 'solidity-utils/contracts/access-control/OwnableWithGuardian.sol';
import {IWithGuardian} from 'solidity-utils/contracts/access-control/interfaces/IWithGuardian.sol';
import {PermissionlessRescuable} from 'solidity-utils/contracts/utils/PermissionlessRescuable.sol';
import {RescuableBase} from 'solidity-utils/contracts/utils/RescuableBase.sol';
import {IPermissionlessRescuable} from 'solidity-utils/contracts/utils/interfaces/IPermissionlessRescuable.sol';
import {IRescuableBase} from 'solidity-utils/contracts/utils/interfaces/IRescuableBase.sol';
import {IERC165} from 'openzeppelin-contracts/contracts/utils/introspection/IERC165.sol';
import {SafeCast} from 'openzeppelin-contracts/contracts/utils/math/SafeCast.sol';
import {ReentrancyGuardTransient} from 'openzeppelin-contracts/contracts/utils/ReentrancyGuardTransient.sol';

import {IReceiver} from 'aave-cre/IReceiver.sol';
import {IExecutorBase} from 'aave-cre/IExecutorBase.sol';
import {IAutomationRouter} from './IAutomationRouter.sol';

/// @title AutomationRouter
/// @author TokenLogic
/// @notice One per chain, shared by every privileged job. Each route accepts the reports of one
/// workflow and passes their payload to one executor, which holds the job's permission.
/// @dev Executors only ever see calls from this router, so it is the one contract tied to
/// Chainlink CRE. If Chainlink replaces its forwarder, the owner calls `setForwarder`: no
/// executor is redeployed and no role is regranted. The router is not meant to hold funds:
/// anyone can send tokens it holds by mistake to the Collector.
contract AutomationRouter is
  IAutomationRouter,
  OwnableWithGuardian,
  PermissionlessRescuable,
  ReentrancyGuardTransient
{
  using SafeCast for uint256;

  /// @dev The offset the workflow id (32 bytes) ends at in the report metadata.
  uint256 internal constant WORKFLOW_ID_END = 32;

  /// @dev The offset the workflow name (10 bytes) ends at in the report metadata.
  uint256 internal constant WORKFLOW_NAME_END = 42;

  /// @dev The offset the workflow owner (20 bytes) ends at in the report metadata. In production
  /// the report id (2 bytes) follows.
  uint256 internal constant WORKFLOW_OWNER_END = 62;

  /// @inheritdoc IAutomationRouter
  uint256 public constant override MAX_SLOT_DRIFT = 5 minutes;

  /// @inheritdoc IAutomationRouter
  uint64 public immutable override CHAIN_SELECTOR;

  /// @inheritdoc IAutomationRouter
  address public immutable override COLLECTOR;

  address internal _forwarder;
  bool internal _paused;

  mapping(bytes32 routeId => Route) internal _routes;

  /// @param forwarder_ The address of the CRE forwarder allowed to call `onReport`.
  /// @param chainSelector_ The CRE chain selector of this chain.
  /// @param collector_ The address of the Aave Collector, which receives rescued funds.
  /// @param initialOwner_ The address of the initial owner.
  /// @param initialGuardian_ The address of the initial guardian.
  constructor(
    address forwarder_,
    uint64 chainSelector_,
    address collector_,
    address initialOwner_,
    address initialGuardian_
  ) OwnableWithGuardian(initialOwner_, initialGuardian_) {
    require(collector_ != address(0) && initialGuardian_ != address(0), ZeroAddress());
    require(chainSelector_ != 0, ZeroChainSelector());

    CHAIN_SELECTOR = chainSelector_;
    COLLECTOR = collector_;
    _setForwarder(forwarder_);
  }

  /// @inheritdoc IReceiver
  function onReport(bytes calldata metadata, bytes calldata report) external nonReentrant {
    require(msg.sender == _forwarder, InvalidForwarder());
    require(!_paused, RouterIsPaused());

    (bytes32 routeId, uint64 chainSelector, uint40 slotTimestamp, bytes memory payload) = abi
      .decode(report, (bytes32, uint64, uint40, bytes));

    require(chainSelector == CHAIN_SELECTOR, InvalidChainSelector());

    Route storage route = _routes[routeId];

    require(route.executor != address(0), UnknownRoute(routeId));
    require(!route.paused, RouteIsPaused(routeId));

    _validateWorkflow(routeId, route, metadata);

    require(
      slotTimestamp > route.lastSlotTimestamp,
      StaleReport(routeId, slotTimestamp, route.lastSlotTimestamp)
    );

    require(
      slotTimestamp <= block.timestamp + MAX_SLOT_DRIFT,
      FutureReport(routeId, slotTimestamp)
    );

    require(
      block.timestamp <= uint256(slotTimestamp) + route.maxReportAge,
      ExpiredReport(routeId, slotTimestamp, route.maxReportAge)
    );

    route.lastSlotTimestamp = slotTimestamp;

    IExecutorBase(route.executor).execute(payload);
    emit ReportExecuted(routeId, slotTimestamp);
  }

  /// @inheritdoc IAutomationRouter
  function setRoute(
    bytes32 routeId,
    bytes32 workflowId,
    address workflowOwner,
    bytes10 workflowName,
    address executor,
    uint40 maxReportAge
  ) external onlyOwner {
    require(routeId != bytes32(0), InvalidRouteId());
    require(workflowId != bytes32(0), InvalidWorkflowId());
    require(workflowOwner != address(0), ZeroAddress());
    require(workflowName != bytes10(0), InvalidWorkflowName());
    require(maxReportAge != 0, InvalidMaxReportAge());
    require(_routes[routeId].executor == address(0), RouteAlreadySet());
    require(
      executor.code.length != 0 && IExecutorBase(executor).ROUTER() == address(this),
      InvalidExecutor()
    );

    _routes[routeId] = Route({
      workflowId: workflowId,
      workflowOwner: workflowOwner,
      workflowName: workflowName,
      executor: executor,
      lastSlotTimestamp: block.timestamp.toUint40(),
      maxReportAge: maxReportAge,
      paused: false
    });

    emit RouteSet(routeId, workflowId, workflowOwner, workflowName, executor, maxReportAge);
  }

  /// @inheritdoc IAutomationRouter
  function removeRoute(bytes32 routeId) external onlyOwner {
    require(_routes[routeId].executor != address(0), UnknownRoute(routeId));

    delete _routes[routeId];

    emit RouteRemoved(routeId);
  }

  /// @inheritdoc IAutomationRouter
  function setForwarder(address newForwarder) external onlyOwner {
    _setForwarder(newForwarder);
  }

  /// @inheritdoc IAutomationRouter
  function pauseRoute(bytes32 routeId) external onlyOwnerOrGuardian {
    _setRoutePaused(routeId, true);
  }

  /// @inheritdoc IAutomationRouter
  function unpauseRoute(bytes32 routeId) external onlyOwner {
    _setRoutePaused(routeId, false);
  }

  /// @inheritdoc IAutomationRouter
  function pause() external onlyOwnerOrGuardian {
    _setPaused(true);
  }

  /// @inheritdoc IAutomationRouter
  function unpause() external onlyOwner {
    _setPaused(false);
  }

  /// @inheritdoc IAutomationRouter
  function getRoute(bytes32 routeId) external view returns (Route memory) {
    return _routes[routeId];
  }

  /// @inheritdoc IAutomationRouter
  function isPaused() external view returns (bool) {
    return _paused;
  }

  /// @inheritdoc IAutomationRouter
  function forwarder() external view returns (address) {
    return _forwarder;
  }

  /// @inheritdoc IPermissionlessRescuable
  function whoShouldReceiveFunds() public view override returns (address) {
    return COLLECTOR;
  }

  /// @inheritdoc IRescuableBase
  function maxRescue(
    address
  ) public pure override(IRescuableBase, RescuableBase) returns (uint256) {
    return type(uint256).max;
  }

  /// @inheritdoc IERC165
  function supportsInterface(bytes4 interfaceId) external pure returns (bool) {
    return
      interfaceId == type(IAutomationRouter).interfaceId ||
      interfaceId == type(IReceiver).interfaceId ||
      interfaceId == type(IWithGuardian).interfaceId ||
      interfaceId == type(IPermissionlessRescuable).interfaceId ||
      interfaceId == type(IRescuableBase).interfaceId ||
      interfaceId == type(IERC165).interfaceId;
  }

  /// @dev Reverts if the workflow in the report metadata is not the workflow of the route.
  /// @param routeId The id of the route.
  /// @param route The route.
  /// @param metadata The report metadata, as passed to `onReport`.
  function _validateWorkflow(
    bytes32 routeId,
    Route storage route,
    bytes calldata metadata
  ) internal view {
    require(metadata.length >= WORKFLOW_OWNER_END, InvalidMetadataLength());

    bytes32 workflowId = bytes32(metadata[:WORKFLOW_ID_END]);
    bytes10 workflowName = bytes10(metadata[WORKFLOW_ID_END:WORKFLOW_NAME_END]);
    address workflowOwner = address(bytes20(metadata[WORKFLOW_NAME_END:WORKFLOW_OWNER_END]));

    require(
      workflowId == route.workflowId &&
        workflowName == route.workflowName &&
        workflowOwner == route.workflowOwner,
      InvalidWorkflow(routeId, workflowId, workflowName, workflowOwner)
    );
  }

  /// @dev Updates the CRE forwarder.
  /// @param newForwarder The address of the new forwarder.
  function _setForwarder(address newForwarder) internal {
    require(newForwarder != address(0), ZeroAddress());
    require(newForwarder != _forwarder, ForwarderAlreadySet());
    _forwarder = newForwarder;

    emit ForwarderSet(newForwarder);
  }

  /// @dev Updates the pause state of a route.
  /// @param routeId The id of the route.
  /// @param paused True to pause the route, false to unpause it.
  function _setRoutePaused(bytes32 routeId, bool paused) internal {
    Route storage route = _routes[routeId];
    require(route.executor != address(0), UnknownRoute(routeId));
    require(route.paused != paused, RouteStateUnchanged());
    route.paused = paused;

    emit RoutePaused(routeId, paused);
  }

  /// @dev Updates the pause state of the router.
  /// @param paused True to pause the router, false to unpause it.
  function _setPaused(bool paused) internal {
    require(_paused != paused, RouterStateUnchanged());
    _paused = paused;

    emit Paused(paused);
  }
}
