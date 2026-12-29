// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {AggregatorInterface} from 'aave-v3-origin/contracts/dependencies/chainlink/AggregatorInterface.sol';
import {IERC165} from 'openzeppelin-contracts/contracts/utils/introspection/IERC165.sol';

import {WorkflowsBase} from './WorkflowsBase.sol';
import {IGasCappedWorkflowsBase} from './IGasCappedWorkflowsBase.sol';

/// @title GasCappedWorkflowsBase
/// @author TokenLogic
/// @notice `WorkflowsBase` whose `checkUpkeep` reports no upkeep while the gas price is above a
/// cap. A feed answer older than `GAS_PRICE_MAX_AGE` is ignored: the robot is not capped until
/// the feed updates.
/// @dev Only `checkUpkeep` is gated: a report already in flight still executes.
abstract contract GasCappedWorkflowsBase is WorkflowsBase, IGasCappedWorkflowsBase {
  /// @inheritdoc IGasCappedWorkflowsBase
  address public immutable GAS_PRICE_ORACLE;

  /// @inheritdoc IGasCappedWorkflowsBase
  uint256 public immutable GAS_PRICE_MAX_AGE;

  uint256 internal _maxGasPrice;

  /// @param gasPriceOracle_ Chainlink gas price feed, or the zero address for no cap.
  /// @param maxGasPrice_ The initial max gas price, in wei. Non-zero with a feed, zero without.
  /// @param gasPriceMaxAge_ Seconds since its last update after which the feed answer is stale.
  /// Non-zero with a feed, zero without.
  constructor(address gasPriceOracle_, uint256 maxGasPrice_, uint256 gasPriceMaxAge_) {
    if (gasPriceOracle_ != address(0)) {
      require(maxGasPrice_ != 0, InvalidMaxGasPrice());
      require(gasPriceMaxAge_ != 0, InvalidGasPriceMaxAge());
      GAS_PRICE_ORACLE = gasPriceOracle_;
      GAS_PRICE_MAX_AGE = gasPriceMaxAge_;
    } else {
      require(maxGasPrice_ == 0 && gasPriceMaxAge_ == 0, GasPriceCapNotSupported());
    }
    emit GasPriceOracleSet(gasPriceOracle_, gasPriceMaxAge_);
    _setMaxGasPrice(maxGasPrice_);
  }

  /// @inheritdoc IGasCappedWorkflowsBase
  function setMaxGasPrice(uint256 maxGasPrice) external onlyOwnerOrGuardian {
    require(GAS_PRICE_ORACLE != address(0), GasPriceCapNotSupported());
    require(maxGasPrice != 0, InvalidMaxGasPrice());
    require(maxGasPrice != _maxGasPrice, MaxGasPriceUnchanged());
    _setMaxGasPrice(maxGasPrice);
  }

  /// @inheritdoc IGasCappedWorkflowsBase
  function getMaxGasPrice() external view returns (uint256) {
    return _maxGasPrice;
  }

  /// @inheritdoc IGasCappedWorkflowsBase
  function isGasPriceInRange() public view returns (bool) {
    if (GAS_PRICE_ORACLE == address(0)) return true;
    (, int256 gasPrice, , uint256 updatedAt, ) = AggregatorInterface(GAS_PRICE_ORACLE)
      .latestRoundData();
    if (block.timestamp > updatedAt + GAS_PRICE_MAX_AGE) return true;
    return gasPrice >= 0 && uint256(gasPrice) <= _maxGasPrice;
  }

  /// @inheritdoc IERC165
  function supportsInterface(
    bytes4 interfaceId
  ) public view virtual override(WorkflowsBase, IERC165) returns (bool) {
    return
      interfaceId == type(IGasCappedWorkflowsBase).interfaceId ||
      super.supportsInterface(interfaceId);
  }

  function _setMaxGasPrice(uint256 maxGasPrice) internal {
    _maxGasPrice = maxGasPrice;
    emit MaxGasPriceSet(maxGasPrice);
  }

  function _isUpkeepAllowed() internal view virtual override returns (bool) {
    return super._isUpkeepAllowed() && isGasPriceInRange();
  }
}
