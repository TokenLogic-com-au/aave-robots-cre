// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import {Test} from 'forge-std/Test.sol';

import {Ownable} from 'openzeppelin-contracts/contracts/access/Ownable.sol';
import {IERC165} from 'openzeppelin-contracts/contracts/utils/introspection/IERC165.sol';
import {ReentrancyGuardTransient} from 'openzeppelin-contracts/contracts/utils/ReentrancyGuardTransient.sol';
import {IWithGuardian} from 'solidity-utils/contracts/access-control/interfaces/IWithGuardian.sol';
import {IPermissionlessRescuable} from 'solidity-utils/contracts/utils/interfaces/IPermissionlessRescuable.sol';
import {IRescuableBase} from 'solidity-utils/contracts/utils/interfaces/IRescuableBase.sol';
import {IReceiver} from 'aave-cre/IReceiver.sol';

import {AutomationRouter} from '../src/AutomationRouter.sol';
import {IAutomationRouter} from '../src/IAutomationRouter.sol';

import {MockExecutor} from '../../shared/tests/mocks/MockExecutor.sol';
import {MockReentrantExecutor} from '../../shared/tests/mocks/MockReentrantExecutor.sol';
import {MockToken} from '../../shared/tests/mocks/MockToken.sol';

contract AutomationRouterTest is Test {
  uint64 internal constant CHAIN_SELECTOR = 5009297550715157269;
  bytes32 internal constant ROUTE_ID = keccak256('sgho-top-up');
  bytes32 internal constant OTHER_ROUTE_ID = keccak256('other');
  bytes32 internal constant WORKFLOW_ID = keccak256('workflow');
  // First 10 characters of the hex sha256 of 'sgho-top-up'.
  bytes10 internal constant WORKFLOW_NAME = bytes10('8d42521a92');
  uint40 internal constant SLOT = 1_000_000;
  // The route is set one second before the slot, so the slot is the first one it accepts.
  uint40 internal constant ROUTE_SET_AT = SLOT - 1;
  uint40 internal constant MAX_REPORT_AGE = 1 hours;
  uint40 internal constant MAX_SLOT_DRIFT = 5 minutes;
  bytes internal constant PAYLOAD = hex'c0ffee';

  AutomationRouter internal router;
  MockExecutor internal executor;

  address internal owner = makeAddr('owner');
  address internal guardian = makeAddr('guardian');
  address internal bob = makeAddr('bob');
  address internal forwarder = makeAddr('forwarder');
  address internal collector = makeAddr('collector');
  address internal workflowOwner = makeAddr('workflowOwner');

  function setUp() public {
    router = new AutomationRouter(forwarder, CHAIN_SELECTOR, collector, owner, guardian);
    executor = new MockExecutor(address(router));
    vm.warp(ROUTE_SET_AT);
    vm.prank(owner);
    router.setRoute(
      ROUTE_ID,
      WORKFLOW_ID,
      workflowOwner,
      WORKFLOW_NAME,
      address(executor),
      MAX_REPORT_AGE
    );
    vm.warp(SLOT);
  }

  function test_constructor() public view {
    assertEq(router.owner(), owner, 'owner');
    assertEq(router.guardian(), guardian, 'guardian');
    assertEq(router.forwarder(), forwarder, 'forwarder');
    assertEq(router.CHAIN_SELECTOR(), CHAIN_SELECTOR, 'chain selector');
    assertEq(router.COLLECTOR(), collector, 'collector');
    assertEq(router.MAX_SLOT_DRIFT(), MAX_SLOT_DRIFT, 'max slot drift');
    assertFalse(router.isPaused(), 'paused');
  }

  function test_constructor_revertsWith_OwnableInvalidOwner() public {
    vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableInvalidOwner.selector, address(0)));
    new AutomationRouter(forwarder, CHAIN_SELECTOR, collector, address(0), guardian);
  }

  function test_constructor_revertsWith_ZeroAddress_whenForwarderIsZero() public {
    vm.expectRevert(IAutomationRouter.ZeroAddress.selector);
    new AutomationRouter(address(0), CHAIN_SELECTOR, collector, owner, guardian);
  }

  function test_constructor_revertsWith_ZeroAddress_whenGuardianIsZero() public {
    vm.expectRevert(IAutomationRouter.ZeroAddress.selector);
    new AutomationRouter(forwarder, CHAIN_SELECTOR, collector, owner, address(0));
  }

  function test_constructor_revertsWith_ZeroAddress_whenCollectorIsZero() public {
    vm.expectRevert(IAutomationRouter.ZeroAddress.selector);
    new AutomationRouter(forwarder, CHAIN_SELECTOR, address(0), owner, guardian);
  }

  function test_constructor_revertsWith_ZeroChainSelector() public {
    vm.expectRevert(IAutomationRouter.ZeroChainSelector.selector);
    new AutomationRouter(forwarder, 0, collector, owner, guardian);
  }

  function test_supportsInterface() public view {
    assertTrue(router.supportsInterface(type(IAutomationRouter).interfaceId), 'IAutomationRouter');
    assertTrue(router.supportsInterface(type(IReceiver).interfaceId), 'IReceiver');
    assertTrue(router.supportsInterface(type(IWithGuardian).interfaceId), 'IWithGuardian');
    assertTrue(
      router.supportsInterface(type(IPermissionlessRescuable).interfaceId),
      'IPermissionlessRescuable'
    );
    assertTrue(router.supportsInterface(type(IRescuableBase).interfaceId), 'IRescuableBase');
    assertTrue(router.supportsInterface(type(IERC165).interfaceId), 'IERC165');
    assertFalse(router.supportsInterface(0xffffffff), 'unknown');
  }

  function test_onReport() public {
    vm.expectEmit(true, true, true, true, address(router));
    emit IAutomationRouter.ReportExecuted(ROUTE_ID, SLOT);
    _onReport(_report(ROUTE_ID, CHAIN_SELECTOR, SLOT));

    assertEq(executor.calls(), 1, 'calls');
    assertEq(executor.lastPayload(), PAYLOAD, 'payload');
    assertEq(router.getRoute(ROUTE_ID).lastSlotTimestamp, SLOT, 'last slot');
  }

  function test_onReport_acceptsMetadataWithoutTheReportId() public {
    vm.prank(forwarder);
    router.onReport(
      abi.encodePacked(WORKFLOW_ID, WORKFLOW_NAME, workflowOwner),
      _report(ROUTE_ID, CHAIN_SELECTOR, SLOT)
    );
    assertEq(executor.calls(), 1, 'calls');
  }

  function test_onReport_revertsWith_InvalidForwarder() public {
    vm.expectRevert(IAutomationRouter.InvalidForwarder.selector);
    vm.prank(bob);
    router.onReport(_metadata(WORKFLOW_ID, WORKFLOW_NAME, workflowOwner), _validReport());
  }

  function test_onReport_revertsWith_RouterIsPaused() public {
    vm.prank(guardian);
    router.pause();
    vm.expectRevert(IAutomationRouter.RouterIsPaused.selector);
    _onReport(_validReport());
  }

  function test_onReport_revertsWith_UnknownRoute() public {
    bytes32 other = keccak256('other');
    vm.expectRevert(abi.encodeWithSelector(IAutomationRouter.UnknownRoute.selector, other));
    _onReport(_report(other, CHAIN_SELECTOR, SLOT));
  }

  function test_onReport_revertsWith_RouteIsPaused() public {
    vm.prank(guardian);
    router.pauseRoute(ROUTE_ID);
    vm.expectRevert(abi.encodeWithSelector(IAutomationRouter.RouteIsPaused.selector, ROUTE_ID));
    _onReport(_validReport());
  }

  function test_onReport_revertsWith_InvalidMetadataLength() public {
    vm.expectRevert(IAutomationRouter.InvalidMetadataLength.selector);
    vm.prank(forwarder);
    router.onReport(abi.encodePacked(WORKFLOW_ID), _validReport());
  }

  function test_onReport_revertsWith_InvalidWorkflow_whenOtherWorkflowId() public {
    _expectInvalidWorkflow(keccak256('other'), WORKFLOW_NAME, workflowOwner);
  }

  function test_onReport_revertsWith_InvalidWorkflow_whenOtherWorkflowName() public {
    _expectInvalidWorkflow(WORKFLOW_ID, bytes10('0000000000'), workflowOwner);
  }

  function test_onReport_revertsWith_InvalidWorkflow_whenOtherWorkflowOwner() public {
    _expectInvalidWorkflow(WORKFLOW_ID, WORKFLOW_NAME, bob);
  }

  function test_onReport_revertsWith_InvalidChainSelector() public {
    vm.expectRevert(IAutomationRouter.InvalidChainSelector.selector);
    _onReport(_report(ROUTE_ID, CHAIN_SELECTOR + 1, SLOT));
  }

  function test_onReport_revertsWith_StaleReport_onReplay() public {
    _onReport(_validReport());
    vm.expectRevert(
      abi.encodeWithSelector(IAutomationRouter.StaleReport.selector, ROUTE_ID, SLOT, SLOT)
    );
    _onReport(_validReport());
  }

  function test_onReport_revertsWith_StaleReport_forAnOlderSlot() public {
    _onReport(_validReport());
    vm.expectRevert(
      abi.encodeWithSelector(IAutomationRouter.StaleReport.selector, ROUTE_ID, SLOT - 1, SLOT)
    );
    _onReport(_report(ROUTE_ID, CHAIN_SELECTOR, SLOT - 1));
  }

  function test_onReport_revertsWith_FutureReport() public {
    uint40 slot = SLOT + MAX_SLOT_DRIFT + 1;
    vm.expectRevert(
      abi.encodeWithSelector(IAutomationRouter.FutureReport.selector, ROUTE_ID, slot)
    );
    _onReport(_report(ROUTE_ID, CHAIN_SELECTOR, slot));
  }

  function test_onReport_atMaxSlotDrift() public {
    uint40 slot = SLOT + MAX_SLOT_DRIFT;
    _onReport(_report(ROUTE_ID, CHAIN_SELECTOR, slot));

    assertEq(executor.calls(), 1, 'calls');
    assertEq(router.getRoute(ROUTE_ID).lastSlotTimestamp, slot, 'last slot');
  }

  function test_fuzz_onReport_withinMaxSlotDrift(uint256 drift) public {
    drift = bound(drift, 1, MAX_SLOT_DRIFT);
    uint40 slot = SLOT + uint40(drift);
    _onReport(_report(ROUTE_ID, CHAIN_SELECTOR, slot));

    assertEq(executor.calls(), 1, 'calls');
    assertEq(router.getRoute(ROUTE_ID).lastSlotTimestamp, slot, 'last slot');
  }

  function test_onReport_acceptsAReportAtItsMaxAge() public {
    vm.warp(SLOT + MAX_REPORT_AGE);
    _onReport(_validReport());
    assertEq(executor.calls(), 1, 'calls');
  }

  function test_onReport_revertsWith_ExpiredReport() public {
    vm.warp(SLOT + MAX_REPORT_AGE + 1);
    vm.expectRevert(
      abi.encodeWithSelector(
        IAutomationRouter.ExpiredReport.selector,
        ROUTE_ID,
        SLOT,
        MAX_REPORT_AGE
      )
    );
    _onReport(_validReport());
  }

  function test_fuzz_onReport_withinMaxAge(uint256 age) public {
    age = bound(age, 0, MAX_REPORT_AGE);
    vm.warp(SLOT + age);

    _onReport(_validReport());

    assertEq(executor.calls(), 1, 'calls');
    assertEq(router.getRoute(ROUTE_ID).lastSlotTimestamp, SLOT, 'last slot');
  }

  function test_fuzz_onReport_revertsWith_ExpiredReport(uint256 age) public {
    age = bound(age, MAX_REPORT_AGE + 1, 365 days);
    vm.warp(SLOT + age);

    vm.expectRevert(
      abi.encodeWithSelector(
        IAutomationRouter.ExpiredReport.selector,
        ROUTE_ID,
        SLOT,
        MAX_REPORT_AGE
      )
    );
    _onReport(_validReport());

    assertEq(executor.calls(), 0, 'calls');
  }

  function test_onReport_keepsTheSlot_whenTheExecutorReverts() public {
    executor.setReverts(true);
    vm.expectRevert(bytes('executor reverted'));
    _onReport(_validReport());
    assertEq(router.getRoute(ROUTE_ID).lastSlotTimestamp, ROUTE_SET_AT, 'slot consumed');

    executor.setReverts(false);
    _onReport(_validReport());
    assertEq(executor.calls(), 1, 'retry not executed');
  }

  function test_onReport_keepsSlotsPerRoute() public {
    MockExecutor otherExecutor = new MockExecutor(address(router));
    vm.prank(owner);
    router.setRoute(
      OTHER_ROUTE_ID,
      WORKFLOW_ID,
      workflowOwner,
      WORKFLOW_NAME,
      address(otherExecutor),
      MAX_REPORT_AGE
    );
    vm.warp(SLOT + 1);

    _onReport(_report(ROUTE_ID, CHAIN_SELECTOR, SLOT + 1));
    _onReport(_report(OTHER_ROUTE_ID, CHAIN_SELECTOR, SLOT + 1));
    assertEq(executor.calls(), 1, 'route executor');
    assertEq(otherExecutor.calls(), 1, 'other route executor');
  }

  function test_setRoute_revertsWith_OwnableUnauthorizedAccount() public {
    vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, guardian));
    vm.prank(guardian);
    router.setRoute(
      OTHER_ROUTE_ID,
      WORKFLOW_ID,
      workflowOwner,
      WORKFLOW_NAME,
      address(executor),
      MAX_REPORT_AGE
    );
  }

  function test_setRoute() public {
    bytes32 workflowId = keccak256('other workflow');
    address otherExecutor = address(new MockExecutor(address(router)));
    vm.expectEmit(true, true, true, true, address(router));
    emit IAutomationRouter.RouteSet(
      OTHER_ROUTE_ID,
      workflowId,
      bob,
      WORKFLOW_NAME,
      otherExecutor,
      2 hours
    );
    vm.prank(owner);
    router.setRoute(OTHER_ROUTE_ID, workflowId, bob, WORKFLOW_NAME, otherExecutor, 2 hours);

    IAutomationRouter.Route memory route = router.getRoute(OTHER_ROUTE_ID);
    assertEq(route.workflowId, workflowId, 'workflow id');
    assertEq(route.workflowOwner, bob, 'workflow owner');
    assertEq(route.workflowName, WORKFLOW_NAME, 'workflow name');
    assertEq(route.executor, otherExecutor, 'executor');
    assertFalse(route.paused, 'paused');
    assertEq(route.lastSlotTimestamp, SLOT, 'last slot');
    assertEq(route.maxReportAge, 2 hours, 'max report age');
  }

  function test_setRoute_revertsWith_RouteAlreadySet() public {
    vm.expectRevert(IAutomationRouter.RouteAlreadySet.selector);
    vm.prank(owner);
    router.setRoute(
      ROUTE_ID,
      WORKFLOW_ID,
      workflowOwner,
      WORKFLOW_NAME,
      address(executor),
      MAX_REPORT_AGE
    );
  }

  function test_setRoute_revertsWith_InvalidRouteId() public {
    vm.expectRevert(IAutomationRouter.InvalidRouteId.selector);
    vm.prank(owner);
    router.setRoute(
      bytes32(0),
      WORKFLOW_ID,
      workflowOwner,
      WORKFLOW_NAME,
      address(executor),
      MAX_REPORT_AGE
    );
  }

  function test_setRoute_revertsWith_InvalidWorkflowId() public {
    vm.expectRevert(IAutomationRouter.InvalidWorkflowId.selector);
    vm.prank(owner);
    router.setRoute(
      OTHER_ROUTE_ID,
      bytes32(0),
      workflowOwner,
      WORKFLOW_NAME,
      address(executor),
      MAX_REPORT_AGE
    );
  }

  function test_setRoute_revertsWith_ZeroAddress() public {
    vm.expectRevert(IAutomationRouter.ZeroAddress.selector);
    vm.prank(owner);
    router.setRoute(
      OTHER_ROUTE_ID,
      WORKFLOW_ID,
      address(0),
      WORKFLOW_NAME,
      address(executor),
      MAX_REPORT_AGE
    );
  }

  function test_setRoute_revertsWith_InvalidWorkflowName() public {
    vm.expectRevert(IAutomationRouter.InvalidWorkflowName.selector);
    vm.prank(owner);
    router.setRoute(
      OTHER_ROUTE_ID,
      WORKFLOW_ID,
      workflowOwner,
      bytes10(0),
      address(executor),
      MAX_REPORT_AGE
    );
  }

  function test_setRoute_revertsWith_InvalidExecutor_whenExecutorIsZero() public {
    vm.expectRevert(IAutomationRouter.InvalidExecutor.selector);
    vm.prank(owner);
    router.setRoute(
      OTHER_ROUTE_ID,
      WORKFLOW_ID,
      workflowOwner,
      WORKFLOW_NAME,
      address(0),
      MAX_REPORT_AGE
    );
  }

  function test_setRoute_revertsWith_InvalidMaxReportAge() public {
    vm.expectRevert(IAutomationRouter.InvalidMaxReportAge.selector);
    vm.prank(owner);
    router.setRoute(
      OTHER_ROUTE_ID,
      WORKFLOW_ID,
      workflowOwner,
      WORKFLOW_NAME,
      address(executor),
      0
    );
  }

  function test_setRoute_revertsWith_InvalidExecutor_whenExecutorHasNoCode() public {
    vm.expectRevert(IAutomationRouter.InvalidExecutor.selector);
    vm.prank(owner);
    router.setRoute(OTHER_ROUTE_ID, WORKFLOW_ID, workflowOwner, WORKFLOW_NAME, bob, MAX_REPORT_AGE);
  }

  function test_setRoute_revertsWith_InvalidExecutor_whenRouterIsNotThisContract() public {
    address foreign = address(new MockExecutor(bob));
    vm.expectRevert(IAutomationRouter.InvalidExecutor.selector);
    vm.prank(owner);
    router.setRoute(
      OTHER_ROUTE_ID,
      WORKFLOW_ID,
      workflowOwner,
      WORKFLOW_NAME,
      foreign,
      MAX_REPORT_AGE
    );
  }

  function test_removeRoute_revertsWith_OwnableUnauthorizedAccount() public {
    vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, guardian));
    vm.prank(guardian);
    router.removeRoute(ROUTE_ID);
  }

  function test_removeRoute() public {
    vm.expectEmit(true, true, true, true, address(router));
    emit IAutomationRouter.RouteRemoved(ROUTE_ID);
    vm.prank(owner);
    router.removeRoute(ROUTE_ID);

    assertEq(router.getRoute(ROUTE_ID).executor, address(0), 'executor');
    vm.expectRevert(abi.encodeWithSelector(IAutomationRouter.UnknownRoute.selector, ROUTE_ID));
    _onReport(_validReport());
  }

  function test_removeRoute_revertsWith_UnknownRoute() public {
    vm.expectRevert(
      abi.encodeWithSelector(IAutomationRouter.UnknownRoute.selector, OTHER_ROUTE_ID)
    );
    vm.prank(owner);
    router.removeRoute(OTHER_ROUTE_ID);
  }

  function test_setRoute_afterRemoveRoute_rejectsEarlierReports() public {
    vm.prank(guardian);
    router.pauseRoute(ROUTE_ID);
    vm.startPrank(owner);
    router.removeRoute(ROUTE_ID);
    router.setRoute(
      ROUTE_ID,
      WORKFLOW_ID,
      workflowOwner,
      WORKFLOW_NAME,
      address(executor),
      MAX_REPORT_AGE
    );
    vm.stopPrank();

    assertFalse(router.getRoute(ROUTE_ID).paused, 'paused');
    vm.expectRevert(
      abi.encodeWithSelector(IAutomationRouter.StaleReport.selector, ROUTE_ID, SLOT, SLOT)
    );
    _onReport(_validReport());

    vm.warp(SLOT + 1);
    _onReport(_report(ROUTE_ID, CHAIN_SELECTOR, SLOT + 1));
    assertEq(executor.calls(), 1, 'calls');
  }

  function test_setForwarder_revertsWith_OwnableUnauthorizedAccount() public {
    vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, guardian));
    vm.prank(guardian);
    router.setForwarder(bob);
  }

  function test_setForwarder() public {
    vm.expectEmit(true, true, true, true, address(router));
    emit IAutomationRouter.ForwarderSet(bob);
    vm.prank(owner);
    router.setForwarder(bob);
    assertEq(router.forwarder(), bob, 'forwarder');

    vm.expectRevert(IAutomationRouter.InvalidForwarder.selector);
    _onReport(_validReport());

    vm.prank(bob);
    router.onReport(_metadata(WORKFLOW_ID, WORKFLOW_NAME, workflowOwner), _validReport());
    assertEq(executor.calls(), 1, 'calls');
  }

  function test_setForwarder_revertsWith_ZeroAddress() public {
    vm.expectRevert(IAutomationRouter.ZeroAddress.selector);
    vm.prank(owner);
    router.setForwarder(address(0));
  }

  function test_setForwarder_revertsWith_ForwarderAlreadySet() public {
    vm.expectRevert(IAutomationRouter.ForwarderAlreadySet.selector);
    vm.prank(owner);
    router.setForwarder(forwarder);
  }

  function test_pauseRoute() public {
    vm.expectEmit(true, true, true, true, address(router));
    emit IAutomationRouter.RoutePaused(ROUTE_ID, true);
    vm.prank(guardian);
    router.pauseRoute(ROUTE_ID);

    assertTrue(router.getRoute(ROUTE_ID).paused, 'paused');
  }

  function test_pauseRoute_revertsWith_OnlyGuardianOrOwnerInvalidCaller() public {
    vm.expectRevert(
      abi.encodeWithSelector(IWithGuardian.OnlyGuardianOrOwnerInvalidCaller.selector, bob)
    );
    vm.prank(bob);
    router.pauseRoute(ROUTE_ID);
  }

  function test_unpauseRoute() public {
    vm.prank(guardian);
    router.pauseRoute(ROUTE_ID);

    vm.expectEmit(true, true, true, true, address(router));
    emit IAutomationRouter.RoutePaused(ROUTE_ID, false);
    vm.prank(owner);
    router.unpauseRoute(ROUTE_ID);

    assertFalse(router.getRoute(ROUTE_ID).paused, 'paused');
  }

  function test_unpauseRoute_revertsWith_OwnableUnauthorizedAccount() public {
    vm.prank(guardian);
    router.pauseRoute(ROUTE_ID);

    vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, guardian));
    vm.prank(guardian);
    router.unpauseRoute(ROUTE_ID);
  }

  function test_pauseRoute_revertsWith_UnknownRoute() public {
    bytes32 other = keccak256('other');
    vm.expectRevert(abi.encodeWithSelector(IAutomationRouter.UnknownRoute.selector, other));
    vm.prank(guardian);
    router.pauseRoute(other);
  }

  function test_pauseRoute_revertsWith_RouteStateUnchanged() public {
    vm.startPrank(owner);
    router.pauseRoute(ROUTE_ID);
    vm.expectRevert(IAutomationRouter.RouteStateUnchanged.selector);
    router.pauseRoute(ROUTE_ID);
    vm.stopPrank();
  }

  function test_unpauseRoute_revertsWith_RouteStateUnchanged() public {
    vm.expectRevert(IAutomationRouter.RouteStateUnchanged.selector);
    vm.prank(owner);
    router.unpauseRoute(ROUTE_ID);
  }

  function test_pause() public {
    vm.expectEmit(true, true, true, true, address(router));
    emit IAutomationRouter.Paused(true);
    vm.prank(guardian);
    router.pause();

    assertTrue(router.isPaused(), 'paused');
  }

  function test_pause_revertsWith_OnlyGuardianOrOwnerInvalidCaller() public {
    vm.expectRevert(
      abi.encodeWithSelector(IWithGuardian.OnlyGuardianOrOwnerInvalidCaller.selector, bob)
    );
    vm.prank(bob);
    router.pause();
  }

  function test_unpause() public {
    vm.prank(guardian);
    router.pause();

    vm.expectEmit(true, true, true, true, address(router));
    emit IAutomationRouter.Paused(false);
    vm.prank(owner);
    router.unpause();

    assertFalse(router.isPaused(), 'paused');
  }

  function test_unpause_revertsWith_OwnableUnauthorizedAccount() public {
    vm.prank(guardian);
    router.pause();

    vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, guardian));
    vm.prank(guardian);
    router.unpause();
  }

  function test_pause_revertsWith_RouterStateUnchanged() public {
    vm.startPrank(owner);
    router.pause();
    vm.expectRevert(IAutomationRouter.RouterStateUnchanged.selector);
    router.pause();
    vm.stopPrank();
  }

  function test_unpause_revertsWith_RouterStateUnchanged() public {
    vm.expectRevert(IAutomationRouter.RouterStateUnchanged.selector);
    vm.prank(owner);
    router.unpause();
  }

  function test_emergencyTokenTransfer() public {
    MockToken token = new MockToken();
    token.mint(address(router), 100);

    vm.expectEmit(true, true, true, true, address(router));
    emit IRescuableBase.ERC20Rescued(bob, address(token), collector, 100);
    vm.prank(bob);
    router.emergencyTokenTransfer(address(token), 100);

    assertEq(token.balanceOf(collector), 100, 'collector');
    assertEq(token.balanceOf(address(router)), 0, 'router');
  }

  function test_emergencyEtherTransfer() public {
    vm.deal(address(router), 1 ether);

    vm.expectEmit(true, true, true, true, address(router));
    emit IRescuableBase.NativeTokensRescued(bob, collector, 1 ether);
    vm.prank(bob);
    router.emergencyEtherTransfer(1 ether);

    assertEq(collector.balance, 1 ether, 'collector');
    assertEq(address(router).balance, 0, 'router');
  }

  function test_whoShouldReceiveFunds() public view {
    assertEq(router.whoShouldReceiveFunds(), collector, 'recipient');
  }

  function test_fuzz_emergencyTokenTransfer(
    address caller,
    uint256 balance,
    uint256 amount
  ) public {
    amount = bound(amount, 0, balance);
    MockToken token = new MockToken();
    token.mint(address(router), balance);

    vm.prank(caller);
    router.emergencyTokenTransfer(address(token), amount);

    assertEq(token.balanceOf(collector), amount, 'collector');
    assertEq(token.balanceOf(address(router)), balance - amount, 'router');
  }

  function test_fuzz_maxRescue(address token) public view {
    assertEq(router.maxRescue(token), type(uint256).max, 'max rescue');
  }

  function test_fuzz_onReport_passesThePayload(bytes memory payload) public {
    _onReport(abi.encode(ROUTE_ID, CHAIN_SELECTOR, SLOT, payload));

    assertEq(executor.calls(), 1, 'calls');
    assertEq(executor.lastPayload(), payload, 'payload');
  }

  function test_fuzz_onReport_revertsWith_UnknownRoute(bytes32 routeId) public {
    vm.assume(routeId != ROUTE_ID);
    vm.expectRevert(abi.encodeWithSelector(IAutomationRouter.UnknownRoute.selector, routeId));
    _onReport(_report(routeId, CHAIN_SELECTOR, SLOT));
  }

  function test_fuzz_onReport_revertsWith_InvalidMetadataLength(uint256 length) public {
    // The workflow owner ends at byte 62.
    length = bound(length, 0, 61);
    vm.expectRevert(IAutomationRouter.InvalidMetadataLength.selector);
    vm.prank(forwarder);
    router.onReport(new bytes(length), _validReport());
  }

  function test_fuzz_onReport_revertsWith_InvalidWorkflow(
    bytes32 workflowId,
    bytes10 workflowName,
    address workflowOwner_
  ) public {
    vm.assume(
      workflowId != WORKFLOW_ID || workflowName != WORKFLOW_NAME || workflowOwner_ != workflowOwner
    );
    _expectInvalidWorkflow(workflowId, workflowName, workflowOwner_);
  }

  function test_fuzz_onReport_revertsWith_InvalidChainSelector(uint64 chainSelector) public {
    vm.assume(chainSelector != CHAIN_SELECTOR);
    vm.expectRevert(IAutomationRouter.InvalidChainSelector.selector);
    _onReport(_report(ROUTE_ID, chainSelector, SLOT));
  }

  function test_fuzz_onReport_revertsWith_StaleReport(uint40 slot) public {
    slot = uint40(bound(slot, 0, ROUTE_SET_AT));
    vm.expectRevert(
      abi.encodeWithSelector(IAutomationRouter.StaleReport.selector, ROUTE_ID, slot, ROUTE_SET_AT)
    );
    _onReport(_report(ROUTE_ID, CHAIN_SELECTOR, slot));
  }

  function test_fuzz_onReport_revertsWith_FutureReport(uint40 slot) public {
    slot = uint40(bound(slot, SLOT + MAX_SLOT_DRIFT + 1, type(uint40).max));
    vm.expectRevert(
      abi.encodeWithSelector(IAutomationRouter.FutureReport.selector, ROUTE_ID, slot)
    );
    _onReport(_report(ROUTE_ID, CHAIN_SELECTOR, slot));
  }

  function test_fuzz_setRoute(
    bytes32 routeId,
    bytes32 workflowId,
    address workflowOwner_,
    bytes10 workflowName,
    uint40 maxReportAge,
    uint40 timestamp
  ) public {
    vm.assume(routeId != bytes32(0) && routeId != ROUTE_ID);
    vm.assume(workflowId != bytes32(0));
    vm.assume(workflowOwner_ != address(0));
    vm.assume(workflowName != bytes10(0));
    maxReportAge = uint40(bound(maxReportAge, 1, type(uint40).max));
    vm.warp(timestamp);

    vm.expectEmit(true, true, true, true, address(router));
    emit IAutomationRouter.RouteSet(
      routeId,
      workflowId,
      workflowOwner_,
      workflowName,
      address(executor),
      maxReportAge
    );
    vm.prank(owner);
    router.setRoute(
      routeId,
      workflowId,
      workflowOwner_,
      workflowName,
      address(executor),
      maxReportAge
    );

    IAutomationRouter.Route memory route = router.getRoute(routeId);
    assertEq(route.workflowId, workflowId, 'workflow id');
    assertEq(route.workflowOwner, workflowOwner_, 'workflow owner');
    assertEq(route.workflowName, workflowName, 'workflow name');
    assertEq(route.executor, address(executor), 'executor');
    assertEq(route.lastSlotTimestamp, timestamp, 'last slot');
    assertEq(route.maxReportAge, maxReportAge, 'max report age');
    assertFalse(route.paused, 'paused');
  }

  /// @dev An executor that is also the forwarder delivers a second, valid report from inside the
  /// first one.
  function test_onReport_revertsWith_ReentrancyGuardReentrantCall() public {
    MockReentrantExecutor reentrant = new MockReentrantExecutor(address(router));
    vm.startPrank(owner);
    router.setForwarder(address(reentrant));
    router.setRoute(
      OTHER_ROUTE_ID,
      WORKFLOW_ID,
      workflowOwner,
      WORKFLOW_NAME,
      address(reentrant),
      MAX_REPORT_AGE
    );
    vm.stopPrank();
    vm.warp(SLOT + 2);

    vm.expectRevert(ReentrancyGuardTransient.ReentrancyGuardReentrantCall.selector);
    reentrant.deliver(
      _metadata(WORKFLOW_ID, WORKFLOW_NAME, workflowOwner),
      _report(OTHER_ROUTE_ID, CHAIN_SELECTOR, SLOT + 1),
      _report(OTHER_ROUTE_ID, CHAIN_SELECTOR, SLOT + 2)
    );
  }

  function _expectInvalidWorkflow(
    bytes32 workflowId,
    bytes10 workflowName,
    address workflowOwner_
  ) internal {
    vm.expectRevert(
      abi.encodeWithSelector(
        IAutomationRouter.InvalidWorkflow.selector,
        ROUTE_ID,
        workflowId,
        workflowName,
        workflowOwner_
      )
    );
    vm.prank(forwarder);
    router.onReport(_metadata(workflowId, workflowName, workflowOwner_), _validReport());
  }

  function _onReport(bytes memory report) internal {
    vm.prank(forwarder);
    router.onReport(_metadata(WORKFLOW_ID, WORKFLOW_NAME, workflowOwner), report);
  }

  /// @dev Production metadata: workflow id, workflow name, workflow owner, report id.
  function _metadata(
    bytes32 workflowId,
    bytes10 workflowName,
    address workflowOwner_
  ) internal pure returns (bytes memory) {
    return abi.encodePacked(workflowId, workflowName, workflowOwner_, bytes2(0x0001));
  }

  function _validReport() internal pure returns (bytes memory) {
    return _report(ROUTE_ID, CHAIN_SELECTOR, SLOT);
  }

  function _report(
    bytes32 routeId,
    uint64 chainSelector,
    uint40 slot
  ) internal pure returns (bytes memory) {
    return abi.encode(routeId, chainSelector, slot, PAYLOAD);
  }
}
