// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {ERC20} from 'openzeppelin-contracts/contracts/token/ERC20/ERC20.sol';
import {ReserveConfiguration} from 'aave-v3-origin/contracts/protocol/libraries/configuration/ReserveConfiguration.sol';
import {DataTypes} from 'aave-v3-origin/contracts/protocol/libraries/types/DataTypes.sol';

/// @dev A pool that only reports the aToken of a reserve, whether it is paused and the amount it
/// has available to withdraw.
contract MockPool {
  using ReserveConfiguration for DataTypes.ReserveConfigurationMap;

  mapping(address asset => DataTypes.ReserveConfigurationMap) internal _configurations;
  mapping(address asset => address) public getReserveAToken;
  mapping(address asset => uint128) public getVirtualUnderlyingBalance;

  function setReserveAToken(address asset, address aToken) external {
    getReserveAToken[asset] = aToken;
  }

  function setVirtualUnderlyingBalance(address asset, uint128 balance) external {
    getVirtualUnderlyingBalance[asset] = balance;
  }

  function setPaused(address asset, bool paused) external {
    DataTypes.ReserveConfigurationMap memory configuration = _configurations[asset];
    configuration.setPaused(paused);
    _configurations[asset] = configuration;
  }

  function getConfiguration(
    address asset
  ) external view returns (DataTypes.ReserveConfigurationMap memory) {
    return _configurations[asset];
  }
}

contract MockAToken is ERC20 {
  address public immutable POOL;

  constructor(address pool) ERC20('aGHO', 'aGHO') {
    POOL = pool;
  }
}

contract MockSGho {
  uint256 public totalAssets;
  uint16 public targetRate;
  bool public paused;

  function setTotalAssets(uint256 totalAssets_) external {
    totalAssets = totalAssets_;
  }

  function setTargetRate(uint16 targetRate_) external {
    targetRate = targetRate_;
  }

  function setPaused(bool paused_) external {
    paused = paused_;
  }
}

contract MockVault {
  address public immutable asset;
  mapping(address owner => uint256) public maxWithdraw;

  constructor(address asset_) {
    asset = asset_;
  }

  function setMaxWithdraw(address owner, uint256 amount) external {
    maxWithdraw[owner] = amount;
  }
}

/// @dev Funding only records its timestamp; tests move the GHO themselves.
contract MockSGhoSteward {
  uint256 public constant MINIMUM_FUNDING_DELAY = 1 days;
  bytes32 public constant FUNDING_MANAGER_ROLE = keccak256('FUNDING_MANAGER_ROLE');

  address public immutable COLLECTOR;
  address public immutable SGHO;
  address public immutable GHO;

  uint256 public getMaxFundingAmount;
  uint256 public getLastFundingTimestamp;

  constructor(address collector, address sGho, address gho, uint256 maxFundingAmount) {
    COLLECTOR = collector;
    SGHO = sGho;
    GHO = gho;
    getMaxFundingAmount = maxFundingAmount;
  }

  function setMaxFundingAmount(uint256 maxFundingAmount) external {
    getMaxFundingAmount = maxFundingAmount;
  }

  function fundSGho(uint256) external {
    getLastFundingTimestamp = block.timestamp;
  }

  function fundSGhoFromAToken(address, uint256) external {
    getLastFundingTimestamp = block.timestamp;
  }

  function fundSGhoFromVault(address, uint256) external {
    getLastFundingTimestamp = block.timestamp;
  }
}
