// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import {Script} from 'forge-std/Script.sol';

import {ChainIds} from 'solidity-utils/contracts/utils/ChainHelpers.sol';
import {GhoEthereum} from 'aave-address-book/GhoEthereum.sol';
import {AaveV3EthereumLidoAssets} from 'aave-address-book/AaveV3EthereumLido.sol';

import {GovernanceOwners} from '../../shared/scripts/GovernanceOwners.sol';

import {SGhoTopUpReceiver} from '../src/SGhoTopUpReceiver.sol';
import {IsGhoSteward} from '../src/IsGhoSteward.sol';

// make deploy-sgho-top-up env=Mainnet|Devnet [dry=1]
contract DeploySGhoTopUpReceiver is Script {
  /// @dev Chainlink KeystoneForwarder on Ethereum.
  address public constant FORWARDER = 0x0b93082D9b3C7C97fAcd250082899BAcf3af3885;

  /// @dev CRE chain selector of Ethereum.
  uint64 public constant CHAIN_SELECTOR = 5009297550715157269;

  /// @dev The Safe owning the Aave CRE workflows on the WorkflowRegistry.
  address public constant WORKFLOW_OWNER = 0x73494691C9B28b91A0b4C9dF213c1893fddA3a3B;

  uint256 public constant BUFFER_DAYS = 2;

  /// @dev The Collector holds Prime GHO aTokens and no GHO vault shares.
  address public constant FUNDING_A_TOKEN = AaveV3EthereumLidoAssets.GHO_A_TOKEN;
  address public constant FUNDING_VAULT = address(0);

  function run() external returns (address) {
    require(block.chainid == ChainIds.MAINNET, 'unsupported chain');
    address steward = GhoEthereum.SGHO_STEWARD;
    // The pinned address book has the steward without funding, until the new one is deployed.
    try IsGhoSteward(steward).getMaxFundingAmount() returns (uint256) {} catch {
      revert('steward cannot fund sGHO');
    }
    (address owner, address guardian) = GovernanceOwners.get(block.chainid);

    vm.startBroadcast();
    SGhoTopUpReceiver receiver = new SGhoTopUpReceiver(
      FORWARDER,
      steward,
      CHAIN_SELECTOR,
      WORKFLOW_OWNER,
      BUFFER_DAYS,
      FUNDING_A_TOKEN,
      FUNDING_VAULT,
      owner,
      guardian
    );
    vm.stopBroadcast();

    return address(receiver);
  }
}
