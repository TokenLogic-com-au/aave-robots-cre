// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import {Script} from 'forge-std/Script.sol';

import {ChainIds} from 'solidity-utils/contracts/utils/ChainHelpers.sol';
import {GhoEthereum} from 'aave-address-book/GhoEthereum.sol';
import {AaveV3EthereumLidoAssets} from 'aave-address-book/AaveV3EthereumLido.sol';

import {SGhoTopUpExecutor} from '../src/SGhoTopUpExecutor.sol';
import {IsGhoSteward} from '../src/IsGhoSteward.sol';

// make deploy-sgho-top-up env=Mainnet [dry=1]
contract DeploySGhoTopUpExecutor is Script {
  /// @dev The `AutomationRouter` on Ethereum, once deployed.
  address public constant ROUTER = address(0);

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
    require(ROUTER != address(0), 'router not deployed');

    vm.startBroadcast();
    SGhoTopUpExecutor executor = new SGhoTopUpExecutor(
      ROUTER,
      steward,
      BUFFER_DAYS,
      FUNDING_A_TOKEN,
      FUNDING_VAULT
    );
    vm.stopBroadcast();

    return address(executor);
  }
}
