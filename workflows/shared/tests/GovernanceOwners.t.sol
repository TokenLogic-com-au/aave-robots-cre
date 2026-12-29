// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Test} from 'forge-std/Test.sol';

import {ChainIds} from 'solidity-utils/contracts/utils/ChainHelpers.sol';
import {GovernanceV3Ethereum} from 'aave-address-book/GovernanceV3Ethereum.sol';
import {GovernanceV3Avalanche} from 'aave-address-book/GovernanceV3Avalanche.sol';
import {GovernanceV3Polygon} from 'aave-address-book/GovernanceV3Polygon.sol';
import {GovernanceV3Optimism} from 'aave-address-book/GovernanceV3Optimism.sol';
import {GovernanceV3Arbitrum} from 'aave-address-book/GovernanceV3Arbitrum.sol';
import {GovernanceV3Base} from 'aave-address-book/GovernanceV3Base.sol';
import {GovernanceV3BNB} from 'aave-address-book/GovernanceV3BNB.sol';
import {GovernanceV3Plasma} from 'aave-address-book/GovernanceV3Plasma.sol';
import {GovernanceV3Monad} from 'aave-address-book/GovernanceV3Monad.sol';

import {GovernanceOwners} from '../scripts/GovernanceOwners.sol';

contract GovernanceOwnersTest is Test {
  function test_get_returnsShortExecutorAndGuardian() public pure {
    _check(
      ChainIds.MAINNET,
      GovernanceV3Ethereum.EXECUTOR_LVL_1,
      GovernanceV3Ethereum.GOVERNANCE_GUARDIAN
    );
    _check(
      ChainIds.AVALANCHE,
      GovernanceV3Avalanche.EXECUTOR_LVL_1,
      GovernanceV3Avalanche.GOVERNANCE_GUARDIAN
    );
    _check(
      ChainIds.POLYGON,
      GovernanceV3Polygon.EXECUTOR_LVL_1,
      GovernanceV3Polygon.GOVERNANCE_GUARDIAN
    );
    _check(
      ChainIds.OPTIMISM,
      GovernanceV3Optimism.EXECUTOR_LVL_1,
      GovernanceV3Optimism.GOVERNANCE_GUARDIAN
    );
    _check(
      ChainIds.ARBITRUM,
      GovernanceV3Arbitrum.EXECUTOR_LVL_1,
      GovernanceV3Arbitrum.GOVERNANCE_GUARDIAN
    );
    _check(ChainIds.BASE, GovernanceV3Base.EXECUTOR_LVL_1, GovernanceV3Base.GOVERNANCE_GUARDIAN);
    _check(ChainIds.BNB, GovernanceV3BNB.EXECUTOR_LVL_1, GovernanceV3BNB.GOVERNANCE_GUARDIAN);
    _check(
      ChainIds.PLASMA,
      GovernanceV3Plasma.EXECUTOR_LVL_1,
      GovernanceV3Plasma.GOVERNANCE_GUARDIAN
    );
    _check(ChainIds.MONAD, GovernanceV3Monad.EXECUTOR_LVL_1, GovernanceV3Monad.GOVERNANCE_GUARDIAN);
  }

  function test_get_revertsWith_UnsupportedChain() public {
    vm.expectRevert(
      abi.encodeWithSelector(GovernanceOwners.UnsupportedChain.selector, ChainIds.ANVIL)
    );
    this.get(ChainIds.ANVIL);
  }

  function get(uint256 chainId) external pure returns (address, address) {
    return GovernanceOwners.get(chainId);
  }

  function _check(uint256 chainId, address expectedOwner, address expectedGuardian) internal pure {
    (address owner, address guardian) = GovernanceOwners.get(chainId);
    assertEq(owner, expectedOwner, 'owner');
    assertEq(guardian, expectedGuardian, 'guardian');
  }
}
