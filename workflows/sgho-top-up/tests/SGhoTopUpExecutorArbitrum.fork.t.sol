// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {Test} from 'forge-std/Test.sol';

import {IERC4626} from 'openzeppelin-contracts/contracts/interfaces/IERC4626.sol';
import {IERC20} from 'openzeppelin-contracts/contracts/token/ERC20/IERC20.sol';
import {AaveV3Arbitrum} from 'aave-address-book/AaveV3Arbitrum.sol';
import {GhoArbitrum} from 'aave-address-book/GhoArbitrum.sol';
import {GovernanceV3Arbitrum} from 'aave-address-book/GovernanceV3Arbitrum.sol';

import {SGhoTopUpExecutor} from '../src/SGhoTopUpExecutor.sol';
import {DeploySGhoTopUpExecutor} from '../scripts/DeploySGhoTopUpExecutor.s.sol';
import {MockSGho, MockSGhoSteward} from './mocks/SGhoMocks.sol';

/// @dev Live GHO, Collector, aToken and vault; sGHO and its steward are mocked, as they are not on
/// Arbitrum yet.
contract SGhoTopUpExecutorArbitrumFork is Test {
  uint256 internal constant FORK_BLOCK = 538196800;
  // A top-up of 1,000 GHO: sGHO owes that and holds nothing, at a zero rate.
  uint256 internal constant TOP_UP = 1_000e18;

  address internal constant GHO = GhoArbitrum.GHO_TOKEN;
  address internal constant COLLECTOR = address(AaveV3Arbitrum.COLLECTOR);

  DeploySGhoTopUpExecutor internal script;
  DeploySGhoTopUpExecutor.Config internal config;
  SGhoTopUpExecutor internal executor;

  function setUp() public {
    vm.createSelectFork('arbitrum', FORK_BLOCK);
    script = new DeploySGhoTopUpExecutor();
    config = script.getConfig(block.chainid);

    MockSGho sGho = new MockSGho();
    sGho.setTotalAssets(TOP_UP);
    executor = new SGhoTopUpExecutor(
      makeAddr('router'),
      address(new MockSGhoSteward(COLLECTOR, address(sGho), GHO, TOP_UP)),
      script.BUFFER_DAYS(),
      script.MIN_BUFFER_DAYS(),
      script.FUNDING_INTERVAL(),
      config.fundingAToken,
      config.fundingVault,
      GovernanceV3Arbitrum.EXECUTOR_LVL_1
    );

    deal(GHO, address(this), TOP_UP + 1e18);
  }

  function test_deployScript_revertsWith_RouterNotDeployed() public {
    vm.expectRevert(DeploySGhoTopUpExecutor.RouterNotDeployed.selector);
    script.run();
  }

  /// At the fork block the Collector does not hold enough GHO, aTokens or vault shares.
  function test_getTopUp_hasNoSource() public view {
    _assertSource(address(0));
  }

  function test_getTopUp_usesTheAToken() public {
    IERC20(GHO).approve(address(AaveV3Arbitrum.POOL), TOP_UP);
    AaveV3Arbitrum.POOL.supply(GHO, TOP_UP, COLLECTOR, 0);
    _assertSource(config.fundingAToken);
  }

  function test_getTopUp_usesTheVault() public {
    IERC20(GHO).approve(config.fundingVault, TOP_UP + 1e18);
    IERC4626(config.fundingVault).deposit(TOP_UP + 1e18, COLLECTOR);
    _assertSource(config.fundingVault);
  }

  function _assertSource(address expected) internal view {
    (uint256 amount, address source) = executor.getTopUp();
    assertEq(amount, TOP_UP, 'amount');
    assertEq(source, expected, 'source');
  }
}
