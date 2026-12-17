// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import {Test} from 'forge-std/Test.sol';

import {IERC20} from 'openzeppelin-contracts/contracts/token/ERC20/IERC20.sol';
import {AaveV3Ethereum} from 'aave-address-book/AaveV3Ethereum.sol';
import {GhoEthereum} from 'aave-address-book/GhoEthereum.sol';

import {SGhoTopUpReceiver} from '../src/SGhoTopUpReceiver.sol';
import {ISGhoTopUpReceiver} from '../src/ISGhoTopUpReceiver.sol';
import {IsGho, IsGhoSteward} from '../src/IsGhoSteward.sol';
import {DeploySGhoTopUpReceiver} from '../scripts/DeploySGhoTopUpReceiver.s.sol';
import {MockSGhoSteward} from './helpers/SGhoMocks.sol';

/// @dev Live sGHO, GHO and Collector. The steward with funding is not deployed yet, so it is mocked.
contract SGhoTopUpReceiverFork is Test {
  uint256 internal constant FORK_BLOCK = 26640297;
  bytes32 internal constant WORKFLOW_ID = keccak256('sgho-top-up');
  uint256 internal constant MAX_FUNDING = 1_000_000e18;
  uint40 internal constant SLOT = 1;

  address internal constant SGHO = GhoEthereum.SGHO;
  address internal constant GHO = GhoEthereum.GHO_TOKEN;
  address internal constant COLLECTOR = address(AaveV3Ethereum.COLLECTOR);

  DeploySGhoTopUpReceiver internal script;
  MockSGhoSteward internal steward;
  SGhoTopUpReceiver internal robot;
  address internal forwarder;
  bytes internal metadata;

  function setUp() public {
    vm.createSelectFork('mainnet', FORK_BLOCK);
    script = new DeploySGhoTopUpReceiver();
    steward = new MockSGhoSteward(COLLECTOR, SGHO, GHO, MAX_FUNDING);
    robot = new SGhoTopUpReceiver(
      script.FORWARDER(),
      address(steward),
      script.CHAIN_SELECTOR(),
      script.WORKFLOW_OWNER(),
      script.BUFFER_DAYS(),
      script.FUNDING_A_TOKEN(),
      script.FUNDING_VAULT(),
      makeAddr('owner'),
      makeAddr('guardian')
    );
    vm.prank(makeAddr('owner'));
    robot.setExpectedWorkflowId(WORKFLOW_ID);

    forwarder = script.FORWARDER();
    metadata = abi.encodePacked(WORKFLOW_ID, bytes10(0), script.WORKFLOW_OWNER(), bytes2(0));
  }

  function test_deployScript_revertsUntilTheStewardCanFund() public {
    vm.expectRevert(bytes('steward cannot fund sGHO'));
    script.run();
  }

  function test_getTopUp_matchesTheSpecFormula() public view {
    uint256 owed = IsGho(SGHO).totalAssets();
    uint256 held = IERC20(GHO).balanceOf(SGHO);
    uint256 buffer = (owed * IsGho(SGHO).targetRate() * script.BUFFER_DAYS()) / (10_000 * 365);

    ISGhoTopUpReceiver.TopUp memory topUp = robot.getTopUp();
    assertEq(topUp.totalAssets, owed, 'owed');
    assertEq(topUp.ghoBalance, held, 'held');
    assertEq(topUp.buffer, buffer, 'buffer');
    assertEq(topUp.amount, owed + buffer - held, 'amount');
    assertEq(uint8(topUp.status), uint8(ISGhoTopUpReceiver.Status.READY), 'status');
  }

  /// At the fork block the Collector's plain GHO does not cover the top-up, so the aToken does.
  function test_getTopUp_fallsBackToTheAToken() public view {
    ISGhoTopUpReceiver.TopUp memory topUp = robot.getTopUp();
    assertLt(IERC20(GHO).balanceOf(COLLECTOR), topUp.amount, 'collector GHO covers the top-up');
    assertEq(uint8(topUp.fundingType), uint8(ISGhoTopUpReceiver.FundingType.A_TOKEN), 'type');
    assertEq(topUp.fundingAddress, script.FUNDING_A_TOKEN(), 'source');
  }

  function test_getTopUp_usesPlainGho_whenTheCollectorCoversIt() public {
    deal(GHO, COLLECTOR, robot.getTopUp().amount);
    ISGhoTopUpReceiver.TopUp memory topUp = robot.getTopUp();
    assertEq(uint8(topUp.fundingType), uint8(ISGhoTopUpReceiver.FundingType.GHO), 'type');
    assertEq(topUp.fundingAddress, GHO, 'source');
  }

  function test_onReport_fundsTheCheckUpkeepReport() public {
    uint256 amount = robot.getTopUp().amount;
    (bool needed, bytes memory performData) = robot.checkUpkeep(abi.encode(SLOT));
    assertTrue(needed, 'upkeep not needed');

    vm.expectCall(
      address(steward),
      abi.encodeCall(IsGhoSteward.fundSGhoFromAToken, (script.FUNDING_A_TOKEN(), amount)),
      1
    );
    vm.prank(forwarder);
    robot.onReport(metadata, performData);
  }

  /// After a top-up sGHO holds what it owes plus the buffer; a day later the gap is about one day
  /// of yield.
  function test_topUp_closesTheGap_andADayLaterReopensByADayOfYield() public {
    (, bytes memory performData) = robot.checkUpkeep(abi.encode(SLOT));
    uint256 amount = robot.getTopUp().amount;
    vm.prank(forwarder);
    robot.onReport(metadata, performData);
    deal(GHO, SGHO, IERC20(GHO).balanceOf(SGHO) + amount);

    ISGhoTopUpReceiver.TopUp memory topUp = robot.getTopUp();
    assertEq(topUp.amount, 0, 'gap left after the top-up');
    assertEq(uint8(topUp.status), uint8(ISGhoTopUpReceiver.Status.NO_GAP), 'status');

    vm.warp(block.timestamp + 1 days);
    topUp = robot.getTopUp();
    uint256 dayOfYield = (topUp.totalAssets * topUp.targetRate) / (10_000 * 365);
    assertApproxEqRel(topUp.amount, dayOfYield, 0.01e18, 'gap after a day');
    assertEq(uint8(topUp.status), uint8(ISGhoTopUpReceiver.Status.READY), 'status after a day');
  }
}
