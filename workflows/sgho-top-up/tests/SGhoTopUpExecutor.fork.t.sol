// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {Test} from 'forge-std/Test.sol';

import {IAccessControl} from 'openzeppelin-contracts/contracts/access/IAccessControl.sol';
import {IERC4626} from 'openzeppelin-contracts/contracts/interfaces/IERC4626.sol';
import {IERC20} from 'openzeppelin-contracts/contracts/token/ERC20/IERC20.sol';
import {AaveV3Ethereum} from 'aave-address-book/AaveV3Ethereum.sol';
import {AaveV3EthereumLido} from 'aave-address-book/AaveV3EthereumLido.sol';
import {GhoEthereum} from 'aave-address-book/GhoEthereum.sol';
import {GovernanceV3Ethereum} from 'aave-address-book/GovernanceV3Ethereum.sol';

import {AutomationRouter} from '../../automation-router/src/AutomationRouter.sol';
import {DeployAutomationRouter} from '../../automation-router/scripts/DeployAutomationRouter.s.sol';

import {SGhoTopUpExecutor} from '../src/SGhoTopUpExecutor.sol';
import {IsGho} from '../src/IsGho.sol';
import {IsGhoSteward} from '../src/IsGhoSteward.sol';
import {DeploySGhoTopUpExecutor} from '../scripts/DeploySGhoTopUpExecutor.s.sol';

/// @dev The deploy script with the router set, as it will be once deployed.
contract DeployWithRouter is DeploySGhoTopUpExecutor {
  address public constant ROUTER = address(0xBEEF);

  function getConfig(uint256 chainId) public pure override returns (Config memory config) {
    config = super.getConfig(chainId);
    config.router = ROUTER;
  }
}

/// @dev Live sGHO, GHO, Collector and steward; the executor is only granted its role.
contract SGhoTopUpExecutorFork is Test {
  uint256 internal constant FORK_BLOCK = 26743700;
  uint40 internal constant MAX_REPORT_AGE = 1 hours;
  uint256 internal constant FINALITY_LAG = 15 minutes;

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
  DeploySGhoTopUpExecutor.Config internal config;
  IsGhoSteward internal steward;
  AutomationRouter internal router;
  SGhoTopUpExecutor internal executor;
  address internal forwarder;

  function setUp() public {
    vm.createSelectFork('mainnet', FORK_BLOCK);
    script = new DeploySGhoTopUpExecutor();
    config = script.getConfig(block.chainid);
    DeployAutomationRouter routerScript = new DeployAutomationRouter();
    forwarder = routerScript.ETHEREUM_FORWARDER();

    router = new AutomationRouter(
      forwarder,
      routerScript.ETHEREUM_CHAIN_SELECTOR(),
      COLLECTOR,
      address(this),
      address(this)
    );
    steward = IsGhoSteward(config.steward);
    executor = new SGhoTopUpExecutor(
      address(router),
      address(steward),
      script.BUFFER_DAYS(),
      script.MIN_BUFFER_DAYS(),
      script.FUNDING_INTERVAL(),
      config.fundingAToken,
      config.fundingVault,
      GovernanceV3Ethereum.EXECUTOR_LVL_1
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

  function test_deployScript_deploysTheExecutor() public {
    DeployWithRouter deployScript = new DeployWithRouter();
    SGhoTopUpExecutor deployed = SGhoTopUpExecutor(deployScript.run());

    assertEq(deployed.owner(), GovernanceV3Ethereum.EXECUTOR_LVL_1, 'owner');
    assertEq(deployed.ROUTER(), deployScript.ROUTER(), 'router');
    assertEq(deployed.STEWARD(), config.steward, 'steward');
    assertEq(deployed.FUNDING_A_TOKEN(), config.fundingAToken, 'aToken');
    assertEq(deployed.FUNDING_VAULT(), config.fundingVault, 'vault');
    assertEq(deployed.getBufferDays(), 7, 'buffer days');
    assertEq(deployed.getMinBufferDays(), 2, 'min buffer days');
    assertEq(deployed.getFundingInterval(), 4 days, 'funding interval');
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

    (uint256 amount, ) = executor.getTopUp();
    assertGt(amount, 0, 'no top-up due');
    assertEq(amount, owed + buffer - held, 'amount');
  }

  /// At the fork block the Collector's plain GHO does not cover the top-up, so the aToken does.
  function test_getTopUp_fallsBackToTheAToken() public view {
    (uint256 amount, address source) = executor.getTopUp();
    assertLt(IERC20(GHO).balanceOf(COLLECTOR), amount, 'collector GHO covers the top-up');
    assertEq(source, config.fundingAToken, 'source');
  }

  function test_getTopUp_usesPlainGho_whenTheCollectorCoversIt() public {
    (uint256 amount, ) = executor.getTopUp();
    deal(GHO, COLLECTOR, amount);

    (, address source) = executor.getTopUp();
    assertEq(source, GHO, 'source');
  }

  function test_router_fundsSGhoFromTheCollector() public {
    (uint256 amount, ) = executor.getTopUp();
    uint256 held = IERC20(GHO).balanceOf(SGHO);
    uint256 collectorATokens = IERC20(config.fundingAToken).balanceOf(COLLECTOR);

    _deliver();

    assertEq(IERC20(GHO).balanceOf(SGHO), held + amount, 'sGHO balance');
    assertApproxEqAbs(
      IERC20(config.fundingAToken).balanceOf(COLLECTOR),
      collectorATokens - amount,
      2,
      'collector aTokens'
    );
    _assertNoTopUp();
  }

  /// The Collector holds no shares of the Aave V4 vault yet: with some, and without aTokens, the
  /// vault covers the top-up.
  function test_router_fundsSGhoFromTheV4Vault() public {
    _giveVaultSharesToTheCollector();
    IERC20 aToken = IERC20(config.fundingAToken);
    uint256 aTokenBalance = aToken.balanceOf(COLLECTOR);
    vm.prank(COLLECTOR);
    aToken.transfer(address(this), aTokenBalance);

    _assertFundsFromTheVault();
  }

  function test_router_fundsSGhoFromTheV4Vault_whenGhoIsPausedInV3() public {
    _giveVaultSharesToTheCollector();
    (, address source) = executor.getTopUp();
    assertEq(source, config.fundingAToken, 'source before the pause');

    vm.prank(GovernanceV3Ethereum.EXECUTOR_LVL_1);
    AaveV3EthereumLido.POOL_CONFIGURATOR.setReservePause(GHO, true);

    _assertFundsFromTheVault();
  }

  /// Four days of yield are close to the steward's maximum, so the amount may be capped.
  function test_topUp_isDueAgainAfterTheFundingInterval() public {
    _deliver();

    vm.warp(block.timestamp + 1 days);
    _assertNoTopUp();
    vm.warp(block.timestamp + 3 days - 1);
    _assertNoTopUp();
    vm.warp(block.timestamp + 1);

    (uint256 amount, ) = executor.getTopUp();
    uint256 held = IERC20(GHO).balanceOf(SGHO);
    uint256 dayOfYield = (IsGho(SGHO).totalAssets() * IsGho(SGHO).targetRate()) / (10_000 * 365);
    assertLe(amount, steward.getMaxFundingAmount(), 'amount above the maximum');
    if (amount < steward.getMaxFundingAmount()) {
      assertApproxEqRel(amount, 4 * dayOfYield, 0.01e18, 'top-up after four days');
    }

    _deliver();
    assertEq(IERC20(GHO).balanceOf(SGHO), held + amount, 'sGHO balance after the second top-up');
  }

  /// Below two days of yield the gap is over five days, above the steward's maximum.
  function test_topUp_isEarlyAndCapped_whenBelowTheMinBuffer() public {
    _deliver();
    vm.warp(block.timestamp + 1 days);
    _assertNoTopUp();

    uint256 held = IsGho(SGHO).totalAssets();
    deal(GHO, SGHO, held);
    (uint256 amount, ) = executor.getTopUp();
    assertEq(amount, steward.getMaxFundingAmount(), 'amount');

    _deliver();
    assertEq(IERC20(GHO).balanceOf(SGHO), held + amount, 'sGHO balance');
  }

  /// Six-hourly runs at the live size and rate, decided at a block finalized 15 minutes before,
  /// never leave sGHO short of what it owes.
  function test_topUp_keepsSGhoCovered_overAMonth() public {
    uint256 fundings;
    for (uint256 i = 0; i < 30 * 4; i++) {
      (uint256 amount, ) = executor.getTopUp();
      vm.warp(block.timestamp + FINALITY_LAG);
      if (amount != 0) {
        _deliver();
        fundings++;
      }
      vm.warp(block.timestamp + 6 hours - FINALITY_LAG);
      assertGe(IERC20(GHO).balanceOf(SGHO), IsGho(SGHO).totalAssets(), 'sGHO short of GHO');
    }
    assertGe(fundings, 7, 'too few fundings');
    assertLe(fundings, 9, 'too many fundings');
  }

  /// Deposits for the Collector, within the 125,000 GHO add cap of the vault.
  function _giveVaultSharesToTheCollector() internal {
    IERC4626 vault = IERC4626(config.fundingVault);
    deal(GHO, address(this), 120_000e18);
    IERC20(GHO).approve(address(vault), 120_000e18);
    vault.deposit(120_000e18, COLLECTOR);
  }

  function _assertFundsFromTheVault() internal {
    IERC4626 vault = IERC4626(config.fundingVault);
    (uint256 amount, address source) = executor.getTopUp();
    assertEq(source, address(vault), 'source');
    uint256 held = IERC20(GHO).balanceOf(SGHO);
    uint256 withdrawable = vault.maxWithdraw(COLLECTOR);

    _deliver();

    assertEq(IERC20(GHO).balanceOf(SGHO), held + amount, 'sGHO balance');
    assertApproxEqAbs(vault.maxWithdraw(COLLECTOR), withdrawable - amount, 2, 'collector shares');
    _assertNoTopUp();
  }

  /// Delivers a report with an empty payload, the way the workflow signs it, with production
  /// metadata.
  function _deliver() internal {
    bytes memory report = abi.encode(
      ROUTE_ID,
      router.CHAIN_SELECTOR(),
      uint40(block.timestamp),
      ''
    );
    vm.prank(forwarder);
    router.onReport(
      abi.encodePacked(WORKFLOW_ID, WORKFLOW_NAME, WORKFLOW_OWNER, bytes2(0x0001)),
      report
    );
  }

  function _assertNoTopUp() internal view {
    (uint256 amount, ) = executor.getTopUp();
    assertEq(amount, 0, 'top-up due');
  }
}
