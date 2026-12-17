// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import {ERC20} from 'openzeppelin-contracts/contracts/token/ERC20/ERC20.sol';

contract MockToken is ERC20 {
  constructor(string memory symbol) ERC20(symbol, symbol) {}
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
  mapping(address owner => uint256) public maxWithdraw;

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
