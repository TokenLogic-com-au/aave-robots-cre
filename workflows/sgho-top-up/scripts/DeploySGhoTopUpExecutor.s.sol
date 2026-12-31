// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.0;

import {Script} from 'forge-std/Script.sol';

import {ChainIds} from 'solidity-utils/contracts/utils/ChainHelpers.sol';
import {AaveV3ArbitrumAssets} from 'aave-address-book/AaveV3Arbitrum.sol';
import {AaveV3EthereumLidoAssets} from 'aave-address-book/AaveV3EthereumLido.sol';
import {AaveV4EthereumTokenizationSpokes} from 'aave-address-book/AaveV4Ethereum.sol';

import {GovernanceOwners} from '../../shared/scripts/GovernanceOwners.sol';

import {SGhoTopUpExecutor} from '../src/SGhoTopUpExecutor.sol';

// make deploy-sgho-top-up env=Mainnet|Arbitrum [dry=1]
contract DeploySGhoTopUpExecutor is Script {
  struct Config {
    address router;
    address steward;
    address fundingAToken;
    address fundingVault;
  }

  error RouterNotDeployed();
  error StewardNotDeployed();

  uint256 public constant BUFFER_DAYS = 7;
  uint256 public constant MIN_BUFFER_DAYS = 2;
  uint256 public constant FUNDING_INTERVAL = 4 days;

  function run() external returns (address) {
    Config memory config = getConfig(block.chainid);
    require(config.router != address(0), RouterNotDeployed());
    require(config.steward != address(0), StewardNotDeployed());
    (address owner, ) = GovernanceOwners.get(block.chainid);

    vm.startBroadcast();
    SGhoTopUpExecutor executor = new SGhoTopUpExecutor(
      config.router,
      config.steward,
      BUFFER_DAYS,
      MIN_BUFFER_DAYS,
      FUNDING_INTERVAL,
      config.fundingAToken,
      config.fundingVault,
      owner
    );
    vm.stopBroadcast();

    return address(executor);
  }

  function getConfig(uint256 chainId) public pure virtual returns (Config memory) {
    if (chainId == ChainIds.MAINNET) {
      return
        Config({
          // The `AutomationRouter`, once deployed.
          router: address(0),
          // The steward with funding. The pinned address book still has the previous one.
          // https://etherscan.io/address/0x3F3af17Ca524c80dc54bd8Fd8EF8184C90F41AE6
          steward: 0x3F3af17Ca524c80dc54bd8Fd8EF8184C90F41AE6,
          // The Prime GHO aToken, which the Collector holds.
          fundingAToken: AaveV3EthereumLidoAssets.GHO_A_TOKEN,
          // The GHO TokenizationSpoke of Aave V4, whose shares the Collector will hold.
          fundingVault: address(AaveV4EthereumTokenizationSpokes.CORE_GHO_TOKENIZATION_SPOKE)
        });
    }
    if (chainId == ChainIds.ARBITRUM) {
      return
        Config({
          // The `AutomationRouter`, once deployed.
          router: address(0),
          // The sGhoSteward, once deployed.
          steward: address(0),
          fundingAToken: AaveV3ArbitrumAssets.GHO_A_TOKEN,
          // The wrapped GHO aToken, as Aave V4 is not on Arbitrum.
          fundingVault: AaveV3ArbitrumAssets.GHO_STATA_TOKEN
        });
    }
    revert GovernanceOwners.UnsupportedChain(chainId);
  }
}
