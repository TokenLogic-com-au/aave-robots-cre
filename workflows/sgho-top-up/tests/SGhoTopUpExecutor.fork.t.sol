// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import {Test} from 'forge-std/Test.sol';

import {IAccessControl} from 'openzeppelin-contracts/contracts/access/IAccessControl.sol';
import {IERC20} from 'openzeppelin-contracts/contracts/token/ERC20/IERC20.sol';
import {AaveV3Ethereum} from 'aave-address-book/AaveV3Ethereum.sol';
import {GhoEthereum} from 'aave-address-book/GhoEthereum.sol';
import {GovernanceV3Ethereum} from 'aave-address-book/GovernanceV3Ethereum.sol';

import {AutomationRouter} from '../../automation-router/src/AutomationRouter.sol';
import {DeployAutomationRouter} from '../../automation-router/scripts/DeployAutomationRouter.s.sol';

import {SGhoTopUpExecutor} from '../src/SGhoTopUpExecutor.sol';
import {ISGhoTopUpExecutor} from '../src/ISGhoTopUpExecutor.sol';
import {IsGho, IsGhoSteward} from '../src/IsGhoSteward.sol';
import {DeploySGhoTopUpExecutor} from '../scripts/DeploySGhoTopUpExecutor.s.sol';

/// @dev Live sGHO, GHO, Collector and steward; the executor is only granted its role.
contract SGhoTopUpExecutorFork is Test {
  uint256 internal constant FORK_BLOCK = 26743700;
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
  IsGhoSteward internal steward;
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
    steward = IsGhoSteward(script.STEWARD());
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
    bytes32 fundingRole = steward.FUNDING_MANAGER_ROLE();
    vm.prank(GovernanceV3Ethereum.EXECUTOR_LVL_1);
    IAccessControl(address(steward)).grantRole(fundingRole, address(executor));

    // A route only accepts slots after the block it was set in.
    vm.warp(block.timestamp + 1);
  }

  function test_deployScript_revertsWith_RouterNotDeployed() public {
    vm.expectRevert(DeploySGhoTopUpExecutor.RouterNotDeployed.selector);
    script.run();
  }

  function test_deployScript_steward_fundsTheLiveSGho() public view {
    assertEq(executor.SGHO(), SGHO, 'sGHO');
    assertEq(executor.GHO(), GHO, 'GHO');
    assertEq(executor.COLLECTOR(), COLLECTOR, 'collector');
  }

  function test_getTopUp_matchesTheFormula() public view {
    uint256 owed = IsGho(SGHO).totalAssets();
    uint256 held = IERC20(GHO).balanceOf(SGHO);
    uint256 buffer = (owed * IsGho(SGHO).targetRate() * script.BUFFER_DAYS()) / (10_000 * 365);

    ISGhoTopUpExecutor.TopUp memory topUp = executor.getTopUp();
    assertEq(topUp.totalAssets, owed, 'owed');
    assertEq(topUp.ghoBalance, held, 'held');
    assertEq(topUp.buffer, buffer, 'buffer');
    assertEq(topUp.gap, owed + buffer - held, 'gap');
    assertEq(topUp.amount, topUp.gap, 'amount');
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

  function test_router_fundsSGhoFromTheCollector() public {
    uint256 amount = executor.getTopUp().amount;
    uint256 held = IERC20(GHO).balanceOf(SGHO);
    uint256 collectorATokens = IERC20(script.FUNDING_A_TOKEN()).balanceOf(COLLECTOR);

    _deliver();

    assertEq(IERC20(GHO).balanceOf(SGHO), held + amount, 'sGHO balance');
    assertApproxEqAbs(
      IERC20(script.FUNDING_A_TOKEN()).balanceOf(COLLECTOR),
      collectorATokens - amount,
      2,
      'collector aTokens'
    );
    _assertStatus(ISGhoTopUpExecutor.Status.NO_GAP);
  }

  /// Four days of yield are close to the steward's maximum, so the amount may be capped.
  function test_topUp_isDueAgainAfterTheFundingInterval() public {
    _deliver();

    vm.warp(block.timestamp + 1 days);
    _assertStatus(ISGhoTopUpExecutor.Status.NOT_DUE);
    vm.warp(block.timestamp + 3 days - 1);
    _assertStatus(ISGhoTopUpExecutor.Status.NOT_DUE);
    vm.warp(block.timestamp + 1);
    _assertStatus(ISGhoTopUpExecutor.Status.READY);

    ISGhoTopUpExecutor.TopUp memory topUp = executor.getTopUp();
    uint256 dayOfYield = (topUp.totalAssets * topUp.targetRate) / (10_000 * 365);
    assertApproxEqRel(topUp.gap, 4 * dayOfYield, 0.01e18, 'gap after four days');

    _deliver();
    assertEq(
      IERC20(GHO).balanceOf(SGHO),
      topUp.ghoBalance + topUp.amount,
      'sGHO balance after the second top-up'
    );
  }

  /// Below two days of yield the gap is over five days, above the steward's maximum.
  function test_topUp_isEarlyAndCapped_whenBelowTheMinBuffer() public {
    _deliver();
    vm.warp(block.timestamp + 1 days);
    _assertStatus(ISGhoTopUpExecutor.Status.NOT_DUE);

    deal(GHO, SGHO, IsGho(SGHO).totalAssets());
    ISGhoTopUpExecutor.TopUp memory topUp = executor.getTopUp();
    assertEq(uint8(topUp.status), uint8(ISGhoTopUpExecutor.Status.READY), 'status');
    assertGt(topUp.gap, topUp.maxFundingAmount, 'gap within the maximum');
    assertEq(topUp.amount, steward.getMaxFundingAmount(), 'amount');

    _deliver();
    assertEq(IERC20(GHO).balanceOf(SGHO), topUp.ghoBalance + topUp.amount, 'sGHO balance');
  }

  /// Six-hourly runs at the live size and rate never leave sGHO short of what it owes.
  function test_topUp_keepsSGhoCovered_overAMonth() public {
    uint256 fundings;
    for (uint256 i = 0; i < 30 * 4; i++) {
      if (executor.getTopUp().status == ISGhoTopUpExecutor.Status.READY) {
        _deliver();
        fundings++;
      }
      vm.warp(block.timestamp + 6 hours);
      assertGe(IERC20(GHO).balanceOf(SGHO), IsGho(SGHO).totalAssets(), 'sGHO short of GHO');
    }
    assertGe(fundings, 7, 'too few fundings');
    assertLe(fundings, 9, 'too many fundings');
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

  function _assertStatus(ISGhoTopUpExecutor.Status expected) internal view {
    assertEq(uint8(executor.getTopUp().status), uint8(expected), 'status');
  }
}
