// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import {Test} from 'forge-std/Test.sol';

import {IExecutorBase} from 'aave-cre/IExecutorBase.sol';

import {AutomationRouter} from '../../automation-router/src/AutomationRouter.sol';

import {SGhoTopUpExecutor} from '../src/SGhoTopUpExecutor.sol';
import {ISGhoTopUpExecutor} from '../src/ISGhoTopUpExecutor.sol';
import {IsGhoSteward} from '../src/IsGhoSteward.sol';
import {MockSGho, MockSGhoSteward, MockToken, MockVault} from './helpers/SGhoMocks.sol';

contract SGhoTopUpExecutorTest is Test {
  uint256 internal constant BUFFER_DAYS = 7;
  uint256 internal constant MAX_FUNDING = 1_000_000e18;

  // Owes 100M GHO at 5%, holds 99.99M.
  uint256 internal constant OWED = 100_000_000e18;
  uint16 internal constant RATE = 500;
  uint256 internal constant HELD = 99_990_000e18;
  uint256 internal constant BUFFER = 95_890_410958904109589041;
  uint256 internal constant MIN_BUFFER = 27_397_260273972602739726;
  uint256 internal constant TOP_UP = 105_890_410958904109589041;

  SGhoTopUpExecutor internal executor;
  MockSGhoSteward internal steward;
  MockSGho internal sGho;
  MockToken internal gho;
  MockToken internal aToken;
  MockVault internal vault;

  address internal router = makeAddr('router');
  address internal bob = makeAddr('bob');
  address internal collector = makeAddr('collector');

  function setUp() public {
    vm.warp(30 days);

    gho = new MockToken('GHO');
    aToken = new MockToken('aGHO');
    vault = new MockVault();
    sGho = new MockSGho();
    steward = new MockSGhoSteward(collector, address(sGho), address(gho), MAX_FUNDING);
    executor = _deploy(router, BUFFER_DAYS, address(aToken), address(vault));

    sGho.setTotalAssets(OWED);
    sGho.setTargetRate(RATE);
    deal(address(gho), address(sGho), HELD);
    deal(address(gho), collector, TOP_UP);
  }

  function test_constructor_setsConfig() public view {
    assertEq(executor.ROUTER(), router, 'router');
    assertEq(executor.STEWARD(), address(steward), 'steward');
    assertEq(executor.SGHO(), address(sGho), 'sGHO');
    assertEq(executor.GHO(), address(gho), 'GHO');
    assertEq(executor.COLLECTOR(), collector, 'collector');
    assertEq(executor.BUFFER_DAYS(), BUFFER_DAYS, 'buffer days');
    assertEq(executor.MIN_BUFFER_DAYS(), 2, 'min buffer days');
    assertEq(executor.FUNDING_INTERVAL(), 4 days, 'funding interval');
    assertEq(executor.FUNDING_A_TOKEN(), address(aToken), 'aToken');
    assertEq(executor.FUNDING_VAULT(), address(vault), 'vault');
  }

  function test_constructor_revertsWith_ZeroAddress_router() public {
    vm.expectRevert(IExecutorBase.ZeroAddress.selector);
    _deploy(address(0), BUFFER_DAYS, address(aToken), address(vault));
  }

  function test_constructor_revertsWith_ZeroAddress_steward() public {
    vm.expectRevert(IExecutorBase.ZeroAddress.selector);
    new SGhoTopUpExecutor(router, address(0), BUFFER_DAYS, address(aToken), address(vault));
  }

  function test_constructor_revertsWith_InvalidBufferDays_whenAboveTheMax() public {
    vm.expectRevert(abi.encodeWithSelector(ISGhoTopUpExecutor.InvalidBufferDays.selector, 8));
    _deploy(router, 8, address(aToken), address(vault));
  }

  function test_constructor_revertsWith_InvalidBufferDays_whenNotAboveTheMinBuffer() public {
    vm.expectRevert(abi.encodeWithSelector(ISGhoTopUpExecutor.InvalidBufferDays.selector, 2));
    _deploy(router, 2, address(aToken), address(vault));
  }

  function test_getTopUp_returnsTheGapAndItsSource() public view {
    ISGhoTopUpExecutor.TopUp memory topUp = executor.getTopUp();
    assertEq(uint8(topUp.status), uint8(ISGhoTopUpExecutor.Status.READY), 'status');
    assertEq(topUp.totalAssets, OWED, 'owed');
    assertEq(topUp.ghoBalance, HELD, 'held');
    assertEq(topUp.targetRate, RATE, 'rate');
    assertEq(topUp.buffer, BUFFER, 'buffer');
    assertEq(topUp.gap, TOP_UP, 'gap');
    assertEq(topUp.amount, TOP_UP, 'amount');
    assertEq(topUp.maxFundingAmount, MAX_FUNDING, 'max funding');
    assertEq(topUp.lastFundingTimestamp, 0, 'last funding');
    assertEq(uint8(topUp.fundingType), uint8(ISGhoTopUpExecutor.FundingType.GHO), 'type');
    assertEq(topUp.fundingAddress, address(gho), 'source');
  }

  function test_getTopUp_noGap_whenHoldingOwedPlusBuffer() public {
    deal(address(gho), address(sGho), OWED + BUFFER);
    ISGhoTopUpExecutor.TopUp memory topUp = executor.getTopUp();
    assertEq(uint8(topUp.status), uint8(ISGhoTopUpExecutor.Status.NO_GAP), 'status');
    assertEq(topUp.amount, 0, 'amount');
  }

  function test_getTopUp_paused_beforeAnyOtherCheck() public {
    sGho.setPaused(true);
    deal(address(gho), collector, 0);
    _assertStatus(ISGhoTopUpExecutor.Status.PAUSED);
  }

  function test_getTopUp_fundingDelay_untilADayAfterTheLastFunding() public {
    steward.fundSGho(1);
    vm.warp(block.timestamp + 1 days - 1);
    _assertStatus(ISGhoTopUpExecutor.Status.FUNDING_DELAY);

    vm.warp(block.timestamp + 1);
    _assertStatus(ISGhoTopUpExecutor.Status.READY);
  }

  function test_getTopUp_notDue_untilTheFundingInterval() public {
    deal(address(gho), address(sGho), OWED + MIN_BUFFER);
    steward.fundSGho(1);
    vm.warp(block.timestamp + 1 days);
    _assertStatus(ISGhoTopUpExecutor.Status.NOT_DUE);

    vm.warp(block.timestamp + 3 days - 1);
    _assertStatus(ISGhoTopUpExecutor.Status.NOT_DUE);

    vm.warp(block.timestamp + 1);
    _assertStatus(ISGhoTopUpExecutor.Status.READY);
  }

  function test_getTopUp_dueBeforeTheInterval_whenBelowTheMinBuffer() public {
    deal(address(gho), address(sGho), OWED + MIN_BUFFER);
    steward.fundSGho(1);
    vm.warp(block.timestamp + 1 days);
    _assertStatus(ISGhoTopUpExecutor.Status.NOT_DUE);

    deal(address(gho), address(sGho), OWED + MIN_BUFFER - 1);
    _assertStatus(ISGhoTopUpExecutor.Status.READY);
  }

  function test_getTopUp_minBufferFollowsTheRate() public {
    deal(address(gho), address(sGho), OWED + MIN_BUFFER);
    steward.fundSGho(1);
    vm.warp(block.timestamp + 1 days);
    _assertStatus(ISGhoTopUpExecutor.Status.NOT_DUE);

    sGho.setTargetRate(RATE + 1);
    _assertStatus(ISGhoTopUpExecutor.Status.READY);
  }

  function test_getTopUp_capsTheAmountAtTheMaxFunding() public {
    steward.setMaxFundingAmount(TOP_UP - 1);
    // Only the capped amount has to be covered.
    deal(address(gho), collector, TOP_UP - 1);

    ISGhoTopUpExecutor.TopUp memory topUp = executor.getTopUp();
    assertEq(uint8(topUp.status), uint8(ISGhoTopUpExecutor.Status.READY), 'status');
    assertEq(topUp.gap, TOP_UP, 'gap');
    assertEq(topUp.amount, TOP_UP - 1, 'amount');
  }

  function test_getTopUp_fundingDisabled_whenTheMaxFundingIsZero() public {
    steward.setMaxFundingAmount(0);
    _assertStatus(ISGhoTopUpExecutor.Status.FUNDING_DISABLED);
  }

  function test_getTopUp_picksAToken_whenGhoShort() public {
    deal(address(gho), collector, TOP_UP - 1);
    deal(address(aToken), collector, TOP_UP);
    deal(address(gho), address(aToken), TOP_UP);
    _assertSource(ISGhoTopUpExecutor.FundingType.A_TOKEN, address(aToken));
  }

  function test_getTopUp_skipsAToken_whenPoolLacksLiquidity() public {
    deal(address(gho), collector, 0);
    deal(address(aToken), collector, TOP_UP);
    deal(address(gho), address(aToken), TOP_UP - 1);
    vault.setMaxWithdraw(collector, TOP_UP);
    _assertSource(ISGhoTopUpExecutor.FundingType.VAULT, address(vault));
  }

  function test_getTopUp_picksVault_whenGhoAndATokenShort() public {
    deal(address(gho), collector, 0);
    deal(address(aToken), collector, TOP_UP - 1);
    deal(address(gho), address(aToken), TOP_UP);
    vault.setMaxWithdraw(collector, TOP_UP);
    _assertSource(ISGhoTopUpExecutor.FundingType.VAULT, address(vault));
  }

  function test_getTopUp_insufficientFunds_whenNoSourceCoversAll() public {
    deal(address(gho), collector, TOP_UP - 1);
    deal(address(aToken), collector, TOP_UP - 1);
    deal(address(gho), address(aToken), TOP_UP);
    vault.setMaxWithdraw(collector, TOP_UP - 1);
    _assertStatus(ISGhoTopUpExecutor.Status.INSUFFICIENT_FUNDS);
  }

  function test_getTopUp_insufficientFunds_withoutFallbackSources() public {
    deal(address(gho), collector, 0);
    deal(address(aToken), collector, TOP_UP);
    deal(address(gho), address(aToken), TOP_UP);
    vault.setMaxWithdraw(collector, TOP_UP);
    executor = _deploy(router, BUFFER_DAYS, address(0), address(0));
    _assertStatus(ISGhoTopUpExecutor.Status.INSUFFICIENT_FUNDS);
  }

  function test_checkUpkeep_returnsTheRequest_whenReady() public view {
    (bool needed, bytes memory payload) = executor.checkUpkeep('');
    assertTrue(needed, 'upkeep not needed');
    assertEq(
      payload,
      _request(ISGhoTopUpExecutor.FundingType.GHO, address(gho), TOP_UP),
      'payload'
    );
  }

  function test_checkUpkeep_returnsFalse_whenNotReady() public {
    sGho.setPaused(true);
    (bool needed, bytes memory payload) = executor.checkUpkeep('');
    assertFalse(needed, 'upkeep needed while paused');
    assertEq(payload.length, 0, 'payload');
  }

  function test_execute_fundsFromGho() public {
    vm.expectCall(address(steward), abi.encodeCall(IsGhoSteward.fundSGho, (TOP_UP)), 1);
    _execute(_request(ISGhoTopUpExecutor.FundingType.GHO, address(gho), TOP_UP));
  }

  function test_execute_fundsFromAToken() public {
    vm.expectCall(
      address(steward),
      abi.encodeCall(IsGhoSteward.fundSGhoFromAToken, (address(aToken), TOP_UP)),
      1
    );
    _execute(_request(ISGhoTopUpExecutor.FundingType.A_TOKEN, address(aToken), TOP_UP));
  }

  function test_execute_fundsFromVault() public {
    vm.expectCall(
      address(steward),
      abi.encodeCall(IsGhoSteward.fundSGhoFromVault, (address(vault), TOP_UP)),
      1
    );
    _execute(_request(ISGhoTopUpExecutor.FundingType.VAULT, address(vault), TOP_UP));
  }

  function test_execute_fundsLessThanTheGap() public {
    vm.expectCall(address(steward), abi.encodeCall(IsGhoSteward.fundSGho, (TOP_UP - 1)), 1);
    _execute(_request(ISGhoTopUpExecutor.FundingType.GHO, address(gho), TOP_UP - 1));
  }

  function test_execute_fundsOnlyTheGap_whenAskedForMore() public {
    vm.expectCall(address(steward), abi.encodeCall(IsGhoSteward.fundSGho, (TOP_UP)), 1);
    _execute(_request(ISGhoTopUpExecutor.FundingType.GHO, address(gho), TOP_UP + 1));
  }

  function test_execute_fundsTheSmallerGap_whenGapShrankSinceTheRequest() public {
    bytes memory request = _validRequest();
    deal(address(gho), address(sGho), HELD + 1_000e18);
    vm.expectCall(address(steward), abi.encodeCall(IsGhoSteward.fundSGho, (TOP_UP - 1_000e18)), 1);
    _execute(request);
  }

  function test_execute_revertsWith_NoGap_whenGapClosedSinceTheRequest() public {
    bytes memory request = _validRequest();
    deal(address(gho), address(sGho), OWED + BUFFER);
    vm.expectRevert(ISGhoTopUpExecutor.NoGap.selector);
    _execute(request);
  }

  function test_execute_revertsWith_NotDue() public {
    bytes memory request = _validRequest();
    deal(address(gho), address(sGho), OWED + MIN_BUFFER);
    steward.fundSGho(1);
    vm.warp(block.timestamp + 4 days - 1);
    vm.expectRevert(ISGhoTopUpExecutor.NotDue.selector);
    _execute(request);
  }

  function test_execute_revertsWith_SGhoPaused_whenPausedSinceTheRequest() public {
    bytes memory request = _validRequest();
    sGho.setPaused(true);
    vm.expectRevert(ISGhoTopUpExecutor.SGhoPaused.selector);
    _execute(request);
  }

  function test_execute_revertsWith_InvalidRouter() public {
    vm.expectRevert(IExecutorBase.InvalidRouter.selector);
    vm.prank(bob);
    executor.execute(_validRequest());
  }

  function test_execute_revertsWith_InvalidFundingSource_whenAddressDoesNotMatchType() public {
    vm.expectRevert(
      abi.encodeWithSelector(
        ISGhoTopUpExecutor.InvalidFundingSource.selector,
        ISGhoTopUpExecutor.FundingType.A_TOKEN,
        address(vault)
      )
    );
    _execute(_request(ISGhoTopUpExecutor.FundingType.A_TOKEN, address(vault), TOP_UP));
  }

  function test_execute_revertsWith_InvalidFundingSource_whenSourceDisabled() public {
    executor = _deploy(router, BUFFER_DAYS, address(aToken), address(0));
    vm.expectRevert(
      abi.encodeWithSelector(
        ISGhoTopUpExecutor.InvalidFundingSource.selector,
        ISGhoTopUpExecutor.FundingType.VAULT,
        address(0)
      )
    );
    _execute(_request(ISGhoTopUpExecutor.FundingType.VAULT, address(0), TOP_UP));
  }

  /// The forwarder delivers a report to the router, which passes the request to the executor.
  function test_executesTheCheckUpkeepRequest_throughTheRouter() public {
    address forwarder = makeAddr('forwarder');
    address workflowOwner = makeAddr('workflowOwner');
    bytes32 routeId = keccak256('sgho-top-up');
    bytes32 workflowId = keccak256('workflow');
    bytes10 workflowName = bytes10('8d42521a92');
    uint64 chainSelector = 5009297550715157269;

    AutomationRouter automationRouter = new AutomationRouter(
      forwarder,
      chainSelector,
      address(this),
      address(this)
    );
    executor = _deploy(address(automationRouter), BUFFER_DAYS, address(aToken), address(vault));
    automationRouter.setRoute(
      routeId,
      workflowId,
      workflowOwner,
      workflowName,
      address(executor),
      1 hours
    );
    vm.warp(block.timestamp + 1);

    (, bytes memory payload) = executor.checkUpkeep('');
    vm.expectCall(address(steward), abi.encodeCall(IsGhoSteward.fundSGho, (TOP_UP)), 1);
    vm.prank(forwarder);
    automationRouter.onReport(
      abi.encodePacked(workflowId, workflowName, workflowOwner, bytes2(0)),
      abi.encode(routeId, chainSelector, uint40(block.timestamp), payload)
    );
    _assertStatus(ISGhoTopUpExecutor.Status.FUNDING_DELAY);
  }

  function _deploy(
    address router_,
    uint256 bufferDays,
    address fundingAToken,
    address fundingVault
  ) internal returns (SGhoTopUpExecutor) {
    return
      new SGhoTopUpExecutor(router_, address(steward), bufferDays, fundingAToken, fundingVault);
  }

  function _execute(bytes memory payload) internal {
    vm.prank(router);
    executor.execute(payload);
  }

  function _validRequest() internal view returns (bytes memory) {
    return _request(ISGhoTopUpExecutor.FundingType.GHO, address(gho), TOP_UP);
  }

  function _request(
    ISGhoTopUpExecutor.FundingType fundingType,
    address fundingAddress,
    uint256 amount
  ) internal pure returns (bytes memory) {
    return
      abi.encode(
        ISGhoTopUpExecutor.FundingRequest({
          fundingType: fundingType,
          fundingAddress: fundingAddress,
          amount: amount
        })
      );
  }

  function _assertStatus(ISGhoTopUpExecutor.Status expected) internal view {
    assertEq(uint8(executor.getTopUp().status), uint8(expected), 'status');
  }

  function _assertSource(ISGhoTopUpExecutor.FundingType fundingType, address source) internal view {
    ISGhoTopUpExecutor.TopUp memory topUp = executor.getTopUp();
    assertEq(uint8(topUp.status), uint8(ISGhoTopUpExecutor.Status.READY), 'status');
    assertEq(uint8(topUp.fundingType), uint8(fundingType), 'type');
    assertEq(topUp.fundingAddress, source, 'source');
    assertEq(topUp.amount, TOP_UP, 'amount');
  }
}
