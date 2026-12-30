// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.0;

import {Script} from 'forge-std/Script.sol';

import {ChainIds} from 'solidity-utils/contracts/utils/ChainHelpers.sol';
import {AaveV3EthereumLidoAssets} from 'aave-address-book/AaveV3EthereumLido.sol';
import {AaveV4EthereumTokenizationSpokes} from 'aave-address-book/AaveV4Ethereum.sol';

import {GovernanceOwners} from '../../shared/scripts/GovernanceOwners.sol';

import {SGhoTopUpExecutor} from '../src/SGhoTopUpExecutor.sol';

// make deploy-sgho-top-up env=Mainnet [dry=1]
contract DeploySGhoTopUpExecutor is Script {
  error RouterNotDeployed();

  /// @dev The `AutomationRouter` on Ethereum, once deployed.
  address public constant ROUTER = address(0);

  /// @dev The steward with funding. The pinned address book still has the previous one.
  /// https://etherscan.io/address/0x3F3af17Ca524c80dc54bd8Fd8EF8184C90F41AE6
  address public constant STEWARD = 0x3F3af17Ca524c80dc54bd8Fd8EF8184C90F41AE6;

  uint256 public constant BUFFER_DAYS = 7;
  uint256 public constant MIN_BUFFER_DAYS = 2;
  uint256 public constant FUNDING_INTERVAL = 4 days;

  /// @dev The Prime GHO aToken, which the Collector holds.
  address public constant FUNDING_A_TOKEN = AaveV3EthereumLidoAssets.GHO_A_TOKEN;

  /// @dev The GHO TokenizationSpoke of Aave V4, whose shares the Collector will hold.
  address public constant FUNDING_VAULT =
    address(AaveV4EthereumTokenizationSpokes.CORE_GHO_TOKENIZATION_SPOKE);

  function run() external returns (address) {
    require(block.chainid == ChainIds.MAINNET, GovernanceOwners.UnsupportedChain(block.chainid));
    require(ROUTER != address(0), RouterNotDeployed());
    (address owner, ) = GovernanceOwners.get(block.chainid);

    vm.startBroadcast();
    SGhoTopUpExecutor executor = new SGhoTopUpExecutor(
      ROUTER,
      STEWARD,
      BUFFER_DAYS,
      MIN_BUFFER_DAYS,
      FUNDING_INTERVAL,
      FUNDING_A_TOKEN,
      FUNDING_VAULT,
      owner
    );
    vm.stopBroadcast();

    return address(executor);
  }
}
