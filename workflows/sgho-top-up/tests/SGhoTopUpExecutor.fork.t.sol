// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import {Test} from 'forge-std/Test.sol';

import {IERC20} from 'openzeppelin-contracts/contracts/token/ERC20/IERC20.sol';
import {AaveV3Ethereum} from 'aave-address-book/AaveV3Ethereum.sol';
import {GhoEthereum} from 'aave-address-book/GhoEthereum.sol';

import {AutomationRouter} from '../../automation-router/src/AutomationRouter.sol';
import {DeployAutomationRouter} from '../../automation-router/scripts/DeployAutomationRouter.s.sol';

import {SGhoTopUpExecutor} from '../src/SGhoTopUpExecutor.sol';
import {ISGhoTopUpExecutor} from '../src/ISGhoTopUpExecutor.sol';
import {IsGho, IsGhoSteward} from '../src/IsGhoSteward.sol';
import {DeploySGhoTopUpExecutor} from '../scripts/DeploySGhoTopUpExecutor.s.sol';
import {MockSGhoSteward} from './helpers/SGhoMocks.sol';

/// @dev Live sGHO, GHO and Collector. The steward with funding is not deployed yet, so it is mocked.
contract SGhoTopUpExecutorFork is Test {
  uint256 internal constant FORK_BLOCK = 26640297;
  uint256 internal constant MAX_FUNDING = 1_000_000e18;
  uint40 internal constant MAX_REPORT_AGE = 1 hours;

  bytes32 internal constant ROUTE_ID = keccak256('sgho-top-up');
  bytes32 internal constant WORKFLOW_ID = keccak256('sgho-top-up workflow');
  // First 10 characters of the hex sha256 of 'sgho-top-up'.
  bytes10 internal constant WORKFLOW_NAME = bytes10('8d42521a92');
  // The Safe owning the Aave CRE workflows on the WorkflowRegistry.
  address internal constant WORKFLOW_OWNER = 0x73494691C9B28b91A0b4C9dF213c1893fddA3a3B;

  address internal constant SGHO = GhoEthereum.SGHO;
  address internal constant GHO = GhoEthereum.GHO_TOKEN;
  address internal constant COLLECTOR = address(AaveV3Ethereum.COLLECTOR);

  DeploySGhoTopUpExecutor internal script;
  MockSGhoSteward internal steward;
  AutomationRouter internal router;
  SGhoTopUpExecutor internal executor;
  address internal forwarder;

  function setUp() public {
    vm.createSelectFork('mainnet', FORK_BLOCK);
    script = new DeploySGhoTopUpExecutor();
    DeployAutomationRouter routerScript = new DeployAutomationRouter();
    forwarder = routerScript.ETHEREUM_FORWARDER();

    router = new AutomationRouter(
      forwarder,
      routerScript.ETHEREUM_CHAIN_SELECTOR(),
      address(this),
      address(this)
    );
    steward = new MockSGhoSteward(COLLECTOR, SGHO, GHO, MAX_FUNDING);
    executor = new SGhoTopUpExecutor(
      address(router),
      address(steward),
      script.BUFFER_DAYS(),
      script.FUNDING_A_TOKEN(),
      script.FUNDING_VAULT()
    );
    router.setRoute(
      ROUTE_ID,
      WORKFLOW_ID,
      WORKFLOW_OWNER,
      WORKFLOW_NAME,
      address(executor),
      MAX_REPORT_AGE
    );
    // A route only accepts slots after the block it was set in.
    vm.warp(block.timestamp + 1);
  }

  function test_deployScript_revertsUntilTheStewardCanFund() public {
    vm.expectRevert(
      abi.encodeWithSelector(
        DeploySGhoTopUpExecutor.StewardCannotFund.selector,
        GhoEthereum.SGHO_STEWARD
      )
    );
    script.run();
  }

  function test_getTopUp_matchesTheSpecFormula() public view {
    uint256 owed = IsGho(SGHO).totalAssets();
    uint256 held = IERC20(GHO).balanceOf(SGHO);
    uint256 buffer = (owed * IsGho(SGHO).targetRate() * script.BUFFER_DAYS()) / (10_000 * 365);

    ISGhoTopUpExecutor.TopUp memory topUp = executor.getTopUp();
    assertEq(topUp.totalAssets, owed, 'owed');
    assertEq(topUp.ghoBalance, held, 'held');
    assertEq(topUp.buffer, buffer, 'buffer');
    assertEq(topUp.amount, owed + buffer - held, 'amount');
    assertEq(uint8(topUp.status), uint8(ISGhoTopUpExecutor.Status.READY), 'status');
  }

  /// At the fork block the Collector's plain GHO does not cover the top-up, so the aToken does.
  function test_getTopUp_fallsBackToTheAToken() public view {
    ISGhoTopUpExecutor.TopUp memory topUp = executor.getTopUp();
    assertLt(IERC20(GHO).balanceOf(COLLECTOR), topUp.amount, 'collector GHO covers the top-up');
    assertEq(uint8(topUp.fundingType), uint8(ISGhoTopUpExecutor.FundingType.A_TOKEN), 'type');
    assertEq(topUp.fundingAddress, script.FUNDING_A_TOKEN(), 'source');
  }

  function test_getTopUp_usesPlainGho_whenTheCollectorCoversIt() public {
    deal(GHO, COLLECTOR, executor.getTopUp().amount);
    ISGhoTopUpExecutor.TopUp memory topUp = executor.getTopUp();
    assertEq(uint8(topUp.fundingType), uint8(ISGhoTopUpExecutor.FundingType.GHO), 'type');
    assertEq(topUp.fundingAddress, GHO, 'source');
  }

  function test_router_fundsTheCheckUpkeepRequest() public {
    uint256 amount = executor.getTopUp().amount;
    vm.expectCall(
      address(steward),
      abi.encodeCall(IsGhoSteward.fundSGhoFromAToken, (script.FUNDING_A_TOKEN(), amount)),
      1
    );
    _deliver();
  }

  /// After a top-up sGHO holds what it owes plus the buffer; a day later the gap is about one day
  /// of yield.
  function test_topUp_closesTheGap_andADayLaterReopensByADayOfYield() public {
    uint256 amount = executor.getTopUp().amount;
    _deliver();
    deal(GHO, SGHO, IERC20(GHO).balanceOf(SGHO) + amount);

    ISGhoTopUpExecutor.TopUp memory topUp = executor.getTopUp();
    assertEq(topUp.amount, 0, 'gap left after the top-up');
    assertEq(uint8(topUp.status), uint8(ISGhoTopUpExecutor.Status.NO_GAP), 'status');

    vm.warp(block.timestamp + 1 days);
    topUp = executor.getTopUp();
    uint256 dayOfYield = (topUp.totalAssets * topUp.targetRate) / (10_000 * 365);
    assertApproxEqRel(topUp.amount, dayOfYield, 0.01e18, 'gap after a day');
    assertEq(uint8(topUp.status), uint8(ISGhoTopUpExecutor.Status.READY), 'status after a day');
  }

  /// Forwards the `checkUpkeep` request the way the workflow signs it, with production metadata.
  function _deliver() internal {
    (bool needed, bytes memory payload) = executor.checkUpkeep('');
    assertTrue(needed, 'upkeep not needed');
    bytes memory report = abi.encode(
      ROUTE_ID,
      router.CHAIN_SELECTOR(),
      uint40(block.timestamp),
      payload
    );
    vm.prank(forwarder);
    router.onReport(
      abi.encodePacked(WORKFLOW_ID, WORKFLOW_NAME, WORKFLOW_OWNER, bytes2(0x0001)),
      report
    );
  }
}
