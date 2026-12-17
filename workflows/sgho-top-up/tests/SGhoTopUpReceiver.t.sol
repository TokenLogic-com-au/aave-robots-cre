// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import {Test} from 'forge-std/Test.sol';

import {Ownable} from 'openzeppelin-contracts/contracts/access/Ownable.sol';

import {IWorkflowsBase} from 'aave-cre/IWorkflowsBase.sol';

import {SGhoTopUpReceiver} from '../src/SGhoTopUpReceiver.sol';
import {ISGhoTopUpReceiver} from '../src/ISGhoTopUpReceiver.sol';
import {IsGhoSteward} from '../src/IsGhoSteward.sol';
import {MockSGho, MockSGhoSteward, MockToken, MockVault} from './helpers/SGhoMocks.sol';

contract SGhoTopUpReceiverTest is Test {
  uint64 internal constant CHAIN_SELECTOR = 5009297550715157269;
  bytes32 internal constant WORKFLOW_ID = keccak256('workflow');
  uint256 internal constant BUFFER_DAYS = 2;
  uint256 internal constant MAX_FUNDING = 1_000_000e18;
  uint40 internal constant SLOT = 1_000_000;

  // The spec's worked example: owes 100M GHO at 5%, holds 99.99M.
  uint256 internal constant OWED = 100_000_000e18;
  uint16 internal constant RATE = 500;
  uint256 internal constant HELD = 99_990_000e18;
  uint256 internal constant BUFFER = 27_397_260273972602739726;
  uint256 internal constant TOP_UP = 37_397_260273972602739726;

  SGhoTopUpReceiver internal robot;
  MockSGhoSteward internal steward;
  MockSGho internal sGho;
  MockToken internal gho;
  MockToken internal aToken;
  MockVault internal vault;

  address internal owner = makeAddr('owner');
  address internal guardian = makeAddr('guardian');
  address internal bob = makeAddr('bob');
  address internal forwarder = makeAddr('forwarder');
  address internal author = makeAddr('author');
  address internal collector = makeAddr('collector');

  function setUp() public {
    vm.warp(30 days);

    gho = new MockToken('GHO');
    aToken = new MockToken('aGHO');
    vault = new MockVault();
    sGho = new MockSGho();
    steward = new MockSGhoSteward(collector, address(sGho), address(gho), MAX_FUNDING);

    robot = new SGhoTopUpReceiver(
      forwarder,
      address(steward),
      CHAIN_SELECTOR,
      author,
      BUFFER_DAYS,
      address(aToken),
      address(vault),
      owner,
      guardian
    );
    vm.prank(owner);
    robot.setExpectedWorkflowId(WORKFLOW_ID);

    sGho.setTotalAssets(OWED);
    sGho.setTargetRate(RATE);
    deal(address(gho), address(sGho), HELD);
    deal(address(gho), collector, TOP_UP);
  }

  function test_constructor_setsConfig() public view {
    assertEq(robot.owner(), owner, 'owner');
    assertEq(robot.guardian(), guardian, 'guardian');
    assertEq(robot.FORWARDER(), forwarder, 'forwarder');
    assertEq(robot.STEWARD(), address(steward), 'steward');
    assertEq(robot.SGHO(), address(sGho), 'sGHO');
    assertEq(robot.GHO(), address(gho), 'GHO');
    assertEq(robot.COLLECTOR(), collector, 'collector');
    assertEq(robot.CHAIN_SELECTOR(), CHAIN_SELECTOR, 'chain selector');
    assertEq(robot.expectedAuthor(), author, 'author');
    assertEq(robot.bufferDays(), BUFFER_DAYS, 'buffer days');
    assertEq(robot.minTopUpAmount(), 0, 'min top-up');
    assertEq(robot.fundingAToken(), address(aToken), 'aToken');
    assertEq(robot.fundingVault(), address(vault), 'vault');
    assertEq(robot.lastSlotTimestamp(), 0, 'last slot');
  }

  function test_constructor_revertsWith_ZeroAddress_forwarder() public {
    vm.expectRevert(ISGhoTopUpReceiver.ZeroAddress.selector);
    _deploy(address(0), CHAIN_SELECTOR, author, BUFFER_DAYS);
  }

  function test_constructor_revertsWith_ZeroAddress_author() public {
    vm.expectRevert(ISGhoTopUpReceiver.ZeroAddress.selector);
    _deploy(forwarder, CHAIN_SELECTOR, address(0), BUFFER_DAYS);
  }

  function test_constructor_revertsWith_InvalidChainSelector() public {
    vm.expectRevert(abi.encodeWithSelector(ISGhoTopUpReceiver.InvalidChainSelector.selector, 0));
    _deploy(forwarder, 0, author, BUFFER_DAYS);
  }

  function test_constructor_revertsWith_InvalidBufferDays() public {
    vm.expectRevert(abi.encodeWithSelector(ISGhoTopUpReceiver.InvalidBufferDays.selector, 8));
    _deploy(forwarder, CHAIN_SELECTOR, author, 8);
  }

  function test_setters_onlyOwner() public {
    bytes memory unauthorized = abi.encodeWithSelector(
      Ownable.OwnableUnauthorizedAccount.selector,
      bob
    );
    vm.startPrank(bob);
    vm.expectRevert(unauthorized);
    robot.setExpectedWorkflowId(bytes32(0));
    vm.expectRevert(unauthorized);
    robot.setExpectedAuthor(bob);
    vm.expectRevert(unauthorized);
    robot.setBufferDays(1);
    vm.expectRevert(unauthorized);
    robot.setMinTopUpAmount(1);
    vm.expectRevert(unauthorized);
    robot.setFundingSources(address(0), address(0));
    vm.stopPrank();
  }

  function test_setters_updateAndEmit() public {
    vm.startPrank(owner);

    vm.expectEmit(address(robot));
    emit ISGhoTopUpReceiver.ExpectedAuthorSet(bob);
    robot.setExpectedAuthor(bob);
    assertEq(robot.expectedAuthor(), bob, 'author');

    vm.expectEmit(address(robot));
    emit ISGhoTopUpReceiver.BufferDaysSet(7);
    robot.setBufferDays(7);
    assertEq(robot.bufferDays(), 7, 'buffer days');

    vm.expectEmit(address(robot));
    emit ISGhoTopUpReceiver.MinTopUpAmountSet(1e18);
    robot.setMinTopUpAmount(1e18);
    assertEq(robot.minTopUpAmount(), 1e18, 'min top-up');

    vm.expectEmit(address(robot));
    emit ISGhoTopUpReceiver.FundingSourcesSet(address(0), address(vault));
    robot.setFundingSources(address(0), address(vault));
    assertEq(robot.fundingAToken(), address(0), 'aToken');
    assertEq(robot.fundingVault(), address(vault), 'vault');

    vm.stopPrank();
  }

  function test_setExpectedAuthor_revertsWith_ZeroAddress() public {
    vm.expectRevert(ISGhoTopUpReceiver.ZeroAddress.selector);
    vm.prank(owner);
    robot.setExpectedAuthor(address(0));
  }

  function test_setBufferDays_revertsWith_InvalidBufferDays() public {
    vm.expectRevert(abi.encodeWithSelector(ISGhoTopUpReceiver.InvalidBufferDays.selector, 8));
    vm.prank(owner);
    robot.setBufferDays(8);
  }

  function test_getTopUp_matchesSpecExample() public view {
    ISGhoTopUpReceiver.TopUp memory topUp = robot.getTopUp();
    assertEq(uint8(topUp.status), uint8(ISGhoTopUpReceiver.Status.READY), 'status');
    assertEq(topUp.totalAssets, OWED, 'owed');
    assertEq(topUp.ghoBalance, HELD, 'held');
    assertEq(topUp.targetRate, RATE, 'rate');
    assertEq(topUp.buffer, BUFFER, 'buffer');
    assertEq(topUp.amount, TOP_UP, 'amount');
    assertEq(uint8(topUp.fundingType), uint8(ISGhoTopUpReceiver.FundingType.GHO), 'type');
    assertEq(topUp.fundingAddress, address(gho), 'source');
  }

  function test_getTopUp_withoutBuffer_fundsOnlyWhatIsOwed() public {
    vm.prank(owner);
    robot.setBufferDays(0);
    assertEq(robot.getTopUp().amount, OWED - HELD, 'amount');
  }

  function test_getTopUp_noGap_whenHoldingOwedPlusBuffer() public {
    deal(address(gho), address(sGho), OWED + BUFFER);
    ISGhoTopUpReceiver.TopUp memory topUp = robot.getTopUp();
    assertEq(uint8(topUp.status), uint8(ISGhoTopUpReceiver.Status.NO_GAP), 'status');
    assertEq(topUp.amount, 0, 'amount');
  }

  function test_getTopUp_noGap_whenNotAboveMinTopUp() public {
    vm.prank(owner);
    robot.setMinTopUpAmount(TOP_UP);
    _assertStatus(ISGhoTopUpReceiver.Status.NO_GAP);
  }

  function test_getTopUp_paused_beforeAnyOtherCheck() public {
    sGho.setPaused(true);
    deal(address(gho), collector, 0);
    _assertStatus(ISGhoTopUpReceiver.Status.PAUSED);
  }

  function test_getTopUp_fundingDelay_untilADayAfterTheLastFunding() public {
    steward.fundSGho(1);
    vm.warp(block.timestamp + 1 days - 1);
    _assertStatus(ISGhoTopUpReceiver.Status.FUNDING_DELAY);

    vm.warp(block.timestamp + 1);
    _assertStatus(ISGhoTopUpReceiver.Status.READY);
  }

  function test_getTopUp_aboveMaxFunding() public {
    steward.setMaxFundingAmount(TOP_UP - 1);
    _assertStatus(ISGhoTopUpReceiver.Status.ABOVE_MAX_FUNDING);
  }

  function test_getTopUp_picksAToken_whenGhoShort() public {
    deal(address(gho), collector, TOP_UP - 1);
    deal(address(aToken), collector, TOP_UP);
    deal(address(gho), address(aToken), TOP_UP);
    _assertSource(ISGhoTopUpReceiver.FundingType.A_TOKEN, address(aToken));
  }

  function test_getTopUp_skipsAToken_whenPoolLacksLiquidity() public {
    deal(address(gho), collector, 0);
    deal(address(aToken), collector, TOP_UP);
    deal(address(gho), address(aToken), TOP_UP - 1);
    vault.setMaxWithdraw(collector, TOP_UP);
    _assertSource(ISGhoTopUpReceiver.FundingType.VAULT, address(vault));
  }

  function test_getTopUp_picksVault_whenGhoAndATokenShort() public {
    deal(address(gho), collector, 0);
    deal(address(aToken), collector, TOP_UP - 1);
    deal(address(gho), address(aToken), TOP_UP);
    vault.setMaxWithdraw(collector, TOP_UP);
    _assertSource(ISGhoTopUpReceiver.FundingType.VAULT, address(vault));
  }

  function test_getTopUp_insufficientFunds_whenNoSourceCoversAll() public {
    deal(address(gho), collector, TOP_UP - 1);
    deal(address(aToken), collector, TOP_UP - 1);
    deal(address(gho), address(aToken), TOP_UP);
    vault.setMaxWithdraw(collector, TOP_UP - 1);
    _assertStatus(ISGhoTopUpReceiver.Status.INSUFFICIENT_FUNDS);
  }

  function test_getTopUp_insufficientFunds_whenSourcesDisabled() public {
    deal(address(gho), collector, 0);
    deal(address(aToken), collector, TOP_UP);
    deal(address(gho), address(aToken), TOP_UP);
    vault.setMaxWithdraw(collector, TOP_UP);
    vm.prank(owner);
    robot.setFundingSources(address(0), address(0));
    _assertStatus(ISGhoTopUpReceiver.Status.INSUFFICIENT_FUNDS);
  }

  function test_checkUpkeep_returnsReport_whenReady() public view {
    (bool needed, bytes memory performData) = robot.checkUpkeep(abi.encode(SLOT));
    assertTrue(needed, 'upkeep not needed');
    assertEq(
      performData,
      _report(ISGhoTopUpReceiver.FundingType.GHO, address(gho), TOP_UP),
      'report'
    );
  }

  function test_checkUpkeep_returnsFalse_whenCheckDataEmpty() public view {
    (bool needed, ) = robot.checkUpkeep('');
    assertFalse(needed, 'upkeep needed with empty checkData');
  }

  function test_checkUpkeep_returnsFalse_whenNotReady() public {
    sGho.setPaused(true);
    (bool needed, ) = robot.checkUpkeep(abi.encode(SLOT));
    assertFalse(needed, 'upkeep needed while paused');
  }

  function test_checkUpkeep_returnsFalse_whenDisabled() public {
    vm.prank(guardian);
    robot.disableAutomation();
    (bool needed, ) = robot.checkUpkeep(abi.encode(SLOT));
    assertFalse(needed, 'upkeep needed while disabled');
  }

  function test_checkUpkeep_returnsFalse_forAnAcceptedSlot() public {
    _onReport(_report(ISGhoTopUpReceiver.FundingType.GHO, address(gho), TOP_UP));
    vm.warp(block.timestamp + 1 days);

    (bool needed, ) = robot.checkUpkeep(abi.encode(SLOT));
    assertFalse(needed, 'upkeep needed for an accepted slot');
    (needed, ) = robot.checkUpkeep(abi.encode(SLOT + 1));
    assertTrue(needed, 'upkeep not needed for a newer slot');
  }

  function test_onReport_fundsFromGho() public {
    vm.expectCall(address(steward), abi.encodeCall(IsGhoSteward.fundSGho, (TOP_UP)), 1);
    _onReport(_report(ISGhoTopUpReceiver.FundingType.GHO, address(gho), TOP_UP));
    assertEq(robot.lastSlotTimestamp(), SLOT, 'last slot');
  }

  function test_onReport_fundsFromAToken() public {
    vm.expectCall(
      address(steward),
      abi.encodeCall(IsGhoSteward.fundSGhoFromAToken, (address(aToken), TOP_UP)),
      1
    );
    _onReport(_report(ISGhoTopUpReceiver.FundingType.A_TOKEN, address(aToken), TOP_UP));
  }

  function test_onReport_fundsFromVault() public {
    vm.expectCall(
      address(steward),
      abi.encodeCall(IsGhoSteward.fundSGhoFromVault, (address(vault), TOP_UP)),
      1
    );
    _onReport(_report(ISGhoTopUpReceiver.FundingType.VAULT, address(vault), TOP_UP));
  }

  function test_onReport_fundsLessThanTheGap() public {
    vm.expectCall(address(steward), abi.encodeCall(IsGhoSteward.fundSGho, (TOP_UP - 1)), 1);
    _onReport(_report(ISGhoTopUpReceiver.FundingType.GHO, address(gho), TOP_UP - 1));
  }

  function test_onReport_checkUpkeepReport_roundTrip() public {
    deal(address(gho), collector, 0);
    deal(address(aToken), collector, TOP_UP);
    deal(address(gho), address(aToken), TOP_UP);
    (, bytes memory performData) = robot.checkUpkeep(abi.encode(SLOT));

    vm.expectCall(
      address(steward),
      abi.encodeCall(IsGhoSteward.fundSGhoFromAToken, (address(aToken), TOP_UP)),
      1
    );
    _onReport(performData);
    _assertStatus(ISGhoTopUpReceiver.Status.FUNDING_DELAY);
  }

  function test_onReport_revertsWith_InvalidSender() public {
    vm.expectRevert(abi.encodeWithSelector(ISGhoTopUpReceiver.InvalidSender.selector, bob));
    vm.prank(bob);
    robot.onReport(_metadata(WORKFLOW_ID, author), _validReport());
  }

  function test_onReport_revertsWith_InvalidWorkflowId_whenOtherWorkflow() public {
    bytes32 other = keccak256('other');
    vm.expectRevert(
      abi.encodeWithSelector(ISGhoTopUpReceiver.InvalidWorkflowId.selector, other, WORKFLOW_ID)
    );
    vm.prank(forwarder);
    robot.onReport(_metadata(other, author), _validReport());
  }

  function test_onReport_revertsWith_InvalidWorkflowId_whenUnset() public {
    vm.prank(owner);
    robot.setExpectedWorkflowId(bytes32(0));
    vm.expectRevert(
      abi.encodeWithSelector(ISGhoTopUpReceiver.InvalidWorkflowId.selector, WORKFLOW_ID, 0)
    );
    vm.prank(forwarder);
    robot.onReport(_metadata(WORKFLOW_ID, author), _validReport());
  }

  function test_onReport_revertsWith_InvalidWorkflowId_whenMetadataEmpty() public {
    vm.expectRevert(
      abi.encodeWithSelector(ISGhoTopUpReceiver.InvalidWorkflowId.selector, 0, WORKFLOW_ID)
    );
    vm.prank(forwarder);
    robot.onReport('', _validReport());
  }

  function test_onReport_revertsWith_InvalidAuthor() public {
    vm.expectRevert(abi.encodeWithSelector(ISGhoTopUpReceiver.InvalidAuthor.selector, bob, author));
    vm.prank(forwarder);
    robot.onReport(_metadata(WORKFLOW_ID, bob), _validReport());
  }

  function test_onReport_revertsWith_InvalidAuthor_whenMetadataHasOnlyTheWorkflowId() public {
    vm.expectRevert(
      abi.encodeWithSelector(ISGhoTopUpReceiver.InvalidAuthor.selector, address(0), author)
    );
    vm.prank(forwarder);
    robot.onReport(abi.encodePacked(WORKFLOW_ID), _validReport());
  }

  function test_onReport_revertsWith_AutomationIsDisabled() public {
    vm.prank(guardian);
    robot.disableAutomation();
    vm.expectRevert(IWorkflowsBase.AutomationIsDisabled.selector);
    _onReport(_validReport());
  }

  function test_onReport_revertsWith_InvalidChainSelector() public {
    ISGhoTopUpReceiver.FundingReport memory funding = _funding(
      ISGhoTopUpReceiver.FundingType.GHO,
      address(gho),
      TOP_UP
    );
    funding.chainSelector = CHAIN_SELECTOR + 1;
    vm.expectRevert(
      abi.encodeWithSelector(ISGhoTopUpReceiver.InvalidChainSelector.selector, CHAIN_SELECTOR + 1)
    );
    _onReport(abi.encode(funding));
  }

  function test_onReport_revertsWith_StaleReport_onReplay() public {
    _onReport(_validReport());
    vm.warp(block.timestamp + 1 days);

    vm.expectRevert(abi.encodeWithSelector(ISGhoTopUpReceiver.StaleReport.selector, SLOT, SLOT));
    _onReport(_validReport());
  }

  function test_onReport_revertsWith_InvalidFundingSource_whenAddressDoesNotMatchType() public {
    vm.expectRevert(
      abi.encodeWithSelector(
        ISGhoTopUpReceiver.InvalidFundingSource.selector,
        ISGhoTopUpReceiver.FundingType.A_TOKEN,
        address(vault)
      )
    );
    _onReport(_report(ISGhoTopUpReceiver.FundingType.A_TOKEN, address(vault), TOP_UP));
  }

  function test_onReport_revertsWith_InvalidFundingSource_whenSourceDisabled() public {
    vm.prank(owner);
    robot.setFundingSources(address(aToken), address(0));
    vm.expectRevert(
      abi.encodeWithSelector(
        ISGhoTopUpReceiver.InvalidFundingSource.selector,
        ISGhoTopUpReceiver.FundingType.VAULT,
        address(0)
      )
    );
    _onReport(_report(ISGhoTopUpReceiver.FundingType.VAULT, address(0), TOP_UP));
  }

  function test_onReport_fundsOnlyTheGap_whenReportAsksForMore() public {
    vm.expectCall(address(steward), abi.encodeCall(IsGhoSteward.fundSGho, (TOP_UP)), 1);
    _onReport(_report(ISGhoTopUpReceiver.FundingType.GHO, address(gho), TOP_UP + 1));
  }

  function test_onReport_fundsTheSmallerGap_whenGapShrankSinceTheReport() public {
    bytes memory report = _validReport();
    deal(address(gho), address(sGho), HELD + 1_000e18);
    vm.expectCall(address(steward), abi.encodeCall(IsGhoSteward.fundSGho, (TOP_UP - 1_000e18)), 1);
    _onReport(report);
  }

  function test_onReport_revertsWith_NoGap_whenGapClosedSinceTheReport() public {
    bytes memory report = _validReport();
    deal(address(gho), address(sGho), OWED + BUFFER);
    vm.expectRevert(ISGhoTopUpReceiver.NoGap.selector);
    _onReport(report);
  }

  function test_onReport_revertsWith_SGhoPaused_whenPausedSinceTheReport() public {
    bytes memory report = _validReport();
    sGho.setPaused(true);
    vm.expectRevert(ISGhoTopUpReceiver.SGhoPaused.selector);
    _onReport(report);
  }

  function _deploy(
    address forwarder_,
    uint64 chainSelector,
    address author_,
    uint256 bufferDays
  ) internal returns (SGhoTopUpReceiver) {
    return
      new SGhoTopUpReceiver(
        forwarder_,
        address(steward),
        chainSelector,
        author_,
        bufferDays,
        address(aToken),
        address(vault),
        owner,
        guardian
      );
  }

  function _onReport(bytes memory report) internal {
    vm.prank(forwarder);
    robot.onReport(_metadata(WORKFLOW_ID, author), report);
  }

  /// @dev CRE metadata: workflow id, workflow name, workflow owner, report id.
  function _metadata(
    bytes32 workflowId,
    address workflowOwner
  ) internal pure returns (bytes memory) {
    return abi.encodePacked(workflowId, bytes10('sgho'), workflowOwner, bytes2(0));
  }

  function _validReport() internal view returns (bytes memory) {
    return _report(ISGhoTopUpReceiver.FundingType.GHO, address(gho), TOP_UP);
  }

  function _report(
    ISGhoTopUpReceiver.FundingType fundingType,
    address fundingAddress,
    uint256 amount
  ) internal pure returns (bytes memory) {
    return abi.encode(_funding(fundingType, fundingAddress, amount));
  }

  function _funding(
    ISGhoTopUpReceiver.FundingType fundingType,
    address fundingAddress,
    uint256 amount
  ) internal pure returns (ISGhoTopUpReceiver.FundingReport memory) {
    return
      ISGhoTopUpReceiver.FundingReport({
        chainSelector: CHAIN_SELECTOR,
        slotTimestamp: SLOT,
        fundingType: fundingType,
        fundingAddress: fundingAddress,
        amount: amount
      });
  }

  function _assertStatus(ISGhoTopUpReceiver.Status expected) internal view {
    assertEq(uint8(robot.getTopUp().status), uint8(expected), 'status');
  }

  function _assertSource(ISGhoTopUpReceiver.FundingType fundingType, address source) internal view {
    ISGhoTopUpReceiver.TopUp memory topUp = robot.getTopUp();
    assertEq(uint8(topUp.status), uint8(ISGhoTopUpReceiver.Status.READY), 'status');
    assertEq(uint8(topUp.fundingType), uint8(fundingType), 'type');
    assertEq(topUp.fundingAddress, source, 'source');
    assertEq(topUp.amount, TOP_UP, 'amount');
  }
}
