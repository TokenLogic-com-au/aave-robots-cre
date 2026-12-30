// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.0;

import {Script} from 'forge-std/Script.sol';

import {ChainIds} from 'solidity-utils/contracts/utils/ChainHelpers.sol';
import {AaveV3Ethereum} from 'aave-address-book/AaveV3Ethereum.sol';

import {GovernanceOwners} from '../../shared/scripts/GovernanceOwners.sol';

import {AutomationRouter} from '../src/AutomationRouter.sol';

// make deploy-automation-router env=Mainnet [dry=1]
contract DeployAutomationRouter is Script {
  /// @dev Chainlink KeystoneForwarder on Ethereum.
  /// https://etherscan.io/address/0x0b93082D9b3C7C97fAcd250082899BAcf3af3885
  address public constant ETHEREUM_FORWARDER = 0x0b93082D9b3C7C97fAcd250082899BAcf3af3885;

  /// @dev CRE chain selector of Ethereum.
  /// https://github.com/smartcontractkit/chain-selectors/blob/main/selectors.yml
  uint64 public constant ETHEREUM_CHAIN_SELECTOR = 5009297550715157269;

  function run() external returns (address) {
    require(block.chainid == ChainIds.MAINNET, GovernanceOwners.UnsupportedChain(block.chainid));
    (address owner, address guardian) = GovernanceOwners.get(block.chainid);

    vm.startBroadcast();
    AutomationRouter router = new AutomationRouter(
      ETHEREUM_FORWARDER,
      ETHEREUM_CHAIN_SELECTOR,
      address(AaveV3Ethereum.COLLECTOR),
      owner,
      guardian
    );
    vm.stopBroadcast();

    return address(router);
  }
}
