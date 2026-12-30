// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {Ownable} from 'openzeppelin-contracts/contracts/access/Ownable.sol';
import {IERC20} from 'openzeppelin-contracts/contracts/token/ERC20/IERC20.sol';
import {IERC4626} from 'openzeppelin-contracts/contracts/interfaces/IERC4626.sol';
import {Math} from 'openzeppelin-contracts/contracts/utils/math/Math.sol';
import {IAToken} from 'aave-v3-origin/contracts/extensions/stata-token/interfaces/IAToken.sol';
import {IPool} from 'aave-v3-origin/contracts/interfaces/IPool.sol';
import {ReserveConfiguration} from 'aave-v3-origin/contracts/protocol/libraries/configuration/ReserveConfiguration.sol';
import {DataTypes} from 'aave-v3-origin/contracts/protocol/libraries/types/DataTypes.sol';

import {ExecutorBase} from 'aave-cre/ExecutorBase.sol';
import {ISGhoTopUpExecutor} from './ISGhoTopUpExecutor.sol';
import {IsGho} from './IsGho.sol';
import {IsGhoSteward} from './IsGhoSteward.sol';

/// @title SGhoTopUpExecutor
/// @author TokenLogic
/// @notice Tops sGHO up to what it owes plus the buffer days of yield, with Collector funds sent
/// through the sGhoSteward, every funding interval or as soon as it holds less than the min buffer
/// days of yield.
/// @dev Holds `FUNDING_MANAGER_ROLE` on the steward and nothing else. The amount and the source of
/// a top-up are computed here when the router calls `execute`: the payload of the report is
/// ignored, so the workflow can only trigger a top-up, not shape it. The steward enforces the
/// role, its minimum funding delay and its maximum funding amount. The owner sets the buffer days,
/// the min buffer days and the funding interval, within bounds, and the floors of the Collector. Changing the steward or a source
/// takes a new executor, granted the role and set on the route.
contract SGhoTopUpExecutor is ExecutorBase, Ownable, ISGhoTopUpExecutor {
  using ReserveConfiguration for DataTypes.ReserveConfigurationMap;

  /// @dev The number of days the annual rate of sGHO is spread over.
  uint256 internal constant DAYS_PER_YEAR = 365;

  /// @dev The denominator of the target rate of sGHO, in basis points.
  uint256 internal constant PERCENTAGE_FACTOR = 10_000;

  /// @inheritdoc ISGhoTopUpExecutor
  uint256 public constant override MAX_BUFFER_DAYS = 7;

  /// @inheritdoc ISGhoTopUpExecutor
  uint256 public constant override MIN_FUNDING_INTERVAL = 1 days;

  /// @inheritdoc ISGhoTopUpExecutor
  uint256 public constant override MAX_FUNDING_INTERVAL = 7 days;

  /// @inheritdoc ISGhoTopUpExecutor
  address public immutable override STEWARD;

  /// @inheritdoc ISGhoTopUpExecutor
  address public immutable override SGHO;

  /// @inheritdoc ISGhoTopUpExecutor
  address public immutable override GHO;

  /// @inheritdoc ISGhoTopUpExecutor
  address public immutable override COLLECTOR;

  /// @inheritdoc ISGhoTopUpExecutor
  address public immutable override FUNDING_A_TOKEN;

  /// @inheritdoc ISGhoTopUpExecutor
  address public immutable override FUNDING_VAULT;

  uint256 internal _bufferDays;
  uint256 internal _minBufferDays;
  uint256 internal _fundingInterval;
  mapping(address source => uint256 floor) internal _collectorFloors;

  /// @param router_ The address of the router allowed to call `execute`.
  /// @param steward_ The address of the sGhoSteward the executor holds `FUNDING_MANAGER_ROLE` on.
  /// @param bufferDays_ The number of days of yield sGHO is topped up with.
  /// @param minBufferDays_ The number of days of yield below which sGHO is topped up early.
  /// @param fundingInterval_ The time between top-ups, in seconds.
  /// @param fundingAToken_ The address of the Collector aToken used when its GHO does not cover a
  /// top-up. It must be the GHO aToken of its pool.
  /// @param fundingVault_ The address of the Collector vault used when neither its GHO nor the
  /// aToken covers a top-up. It must be a GHO vault other than sGHO.
  /// @param initialOwner_ The address of the initial owner.
  constructor(
    address router_,
    address steward_,
    uint256 bufferDays_,
    uint256 minBufferDays_,
    uint256 fundingInterval_,
    address fundingAToken_,
    address fundingVault_,
    address initialOwner_
  ) ExecutorBase(router_) Ownable(initialOwner_) {
    require(
      steward_ != address(0) && fundingAToken_ != address(0) && fundingVault_ != address(0),
      ZeroAddress()
    );

    address sGho = IsGhoSteward(steward_).SGHO();
    address gho = IsGhoSteward(steward_).GHO();
    // The checks the steward makes on a funding source, made here so that a wrong one fails the
    // deployment and not every top-up.
    require(
      IPool(IAToken(fundingAToken_).POOL()).getReserveAToken(gho) == fundingAToken_,
      InvalidFundingSource()
    );
    require(
      fundingVault_ != sGho && IERC4626(fundingVault_).asset() == gho,
      InvalidFundingSource()
    );

    STEWARD = steward_;
    SGHO = sGho;
    GHO = gho;
    COLLECTOR = IsGhoSteward(steward_).COLLECTOR();
    FUNDING_A_TOKEN = fundingAToken_;
    FUNDING_VAULT = fundingVault_;

    _setBufferDays(bufferDays_);
    _setMinBufferDays(minBufferDays_);
    _setFundingInterval(fundingInterval_);
  }

  /// @inheritdoc ISGhoTopUpExecutor
  function setBufferDays(uint256 bufferDays) external onlyOwner {
    _setBufferDays(bufferDays);
  }

  /// @inheritdoc ISGhoTopUpExecutor
  function setMinBufferDays(uint256 minBufferDays) external onlyOwner {
    _setMinBufferDays(minBufferDays);
  }

  /// @inheritdoc ISGhoTopUpExecutor
  function setFundingInterval(uint256 fundingInterval) external onlyOwner {
    _setFundingInterval(fundingInterval);
  }

  /// @inheritdoc ISGhoTopUpExecutor
  function setCollectorFloor(address source, uint256 floor) external onlyOwner {
    require(
      source == GHO || source == FUNDING_A_TOKEN || source == FUNDING_VAULT,
      InvalidFundingSource()
    );
    require(floor != _collectorFloors[source], CollectorFloorUnchanged());
    _collectorFloors[source] = floor;

    emit CollectorFloorSet(source, floor);
  }

  /// @inheritdoc ISGhoTopUpExecutor
  function getTopUp() external view returns (uint256 amount, address source) {
    return _getTopUp();
  }

  /// @inheritdoc ISGhoTopUpExecutor
  function getBufferDays() external view returns (uint256) {
    return _bufferDays;
  }

  /// @inheritdoc ISGhoTopUpExecutor
  function getMinBufferDays() external view returns (uint256) {
    return _minBufferDays;
  }

  /// @inheritdoc ISGhoTopUpExecutor
  function getFundingInterval() external view returns (uint256) {
    return _fundingInterval;
  }

  /// @inheritdoc ISGhoTopUpExecutor
  function getCollectorFloor(address source) external view returns (uint256) {
    return _collectorFloors[source];
  }

  /// @dev Funds sGHO with the top-up due at execution. The payload is ignored.
  function _execute(bytes calldata) internal override {
    (uint256 amount, address source) = _getTopUp();
    require(amount != 0, NoTopUpDue());
    require(source != address(0), InsufficientFunds());

    if (source == GHO) {
      IsGhoSteward(STEWARD).fundSGho(amount);
    } else if (source == FUNDING_A_TOKEN) {
      IsGhoSteward(STEWARD).fundSGhoFromAToken(source, amount);
    } else {
      IsGhoSteward(STEWARD).fundSGhoFromVault(source, amount);
    }
  }

  /// @dev Updates the buffer days.
  /// @param bufferDays The number of days of yield.
  function _setBufferDays(uint256 bufferDays) internal {
    require(bufferDays > _minBufferDays && bufferDays <= MAX_BUFFER_DAYS, InvalidBufferDays());
    require(bufferDays != _bufferDays, BufferDaysUnchanged());
    _bufferDays = bufferDays;

    emit BufferDaysSet(bufferDays);
  }

  /// @dev Updates the min buffer days.
  /// @param minBufferDays The number of days of yield.
  function _setMinBufferDays(uint256 minBufferDays) internal {
    require(minBufferDays != 0 && minBufferDays < _bufferDays, InvalidMinBufferDays());
    require(minBufferDays != _minBufferDays, MinBufferDaysUnchanged());
    _minBufferDays = minBufferDays;

    emit MinBufferDaysSet(minBufferDays);
  }

  /// @dev Updates the funding interval.
  /// @param fundingInterval The funding interval, in seconds.
  function _setFundingInterval(uint256 fundingInterval) internal {
    require(
      fundingInterval >= MIN_FUNDING_INTERVAL && fundingInterval <= MAX_FUNDING_INTERVAL,
      InvalidFundingInterval()
    );
    require(fundingInterval != _fundingInterval, FundingIntervalUnchanged());
    _fundingInterval = fundingInterval;

    emit FundingIntervalSet(fundingInterval);
  }

  /// @dev Returns the top-up due now and the source that covers it.
  /// @return amount The amount of GHO to fund sGHO with, zero if no top-up is due.
  /// @return source The address of the source, zero if no source covers the amount.
  function _getTopUp() internal view returns (uint256 amount, address source) {
    if (IsGho(SGHO).paused()) return (0, address(0));

    uint256 totalAssets = IsGho(SGHO).totalAssets();
    uint256 ghoBalance = IERC20(GHO).balanceOf(SGHO);
    uint256 targetRate = IsGho(SGHO).targetRate();

    uint256 targetBalance = totalAssets + _yield(totalAssets, targetRate, _bufferDays);
    if (ghoBalance >= targetBalance) return (0, address(0));

    uint256 lastFunding = IsGhoSteward(STEWARD).getLastFundingTimestamp();
    if (block.timestamp < lastFunding + IsGhoSteward(STEWARD).MINIMUM_FUNDING_DELAY()) {
      return (0, address(0));
    }
    // Due every funding interval, or earlier once sGHO holds less than the min buffer days of yield.
    if (
      block.timestamp < lastFunding + _fundingInterval &&
      ghoBalance >= totalAssets + _yield(totalAssets, targetRate, _minBufferDays)
    ) {
      return (0, address(0));
    }

    amount = Math.min(targetBalance - ghoBalance, IsGhoSteward(STEWARD).getMaxFundingAmount());
    if (amount == 0) return (0, address(0));

    source = _getSource(amount);
  }

  /// @dev Returns the first source that covers the whole amount above its floor: the GHO of the
  /// Collector, its aToken, then its vault. Sources are not combined, as the steward funds from one
  /// at a time.
  /// @param amount The amount of GHO to cover.
  /// @return The address of the source, zero if none covers the amount.
  function _getSource(uint256 amount) internal view returns (address) {
    if (_aboveFloor(GHO, IERC20(GHO).balanceOf(COLLECTOR)) >= amount) return GHO;

    // The aToken is withdrawn from its pool, which must have GHO available and not paused.
    IPool pool = IPool(IAToken(FUNDING_A_TOKEN).POOL());
    if (!pool.getConfiguration(GHO).getPaused()) {
      uint256 aTokens = _aboveFloor(FUNDING_A_TOKEN, IERC20(FUNDING_A_TOKEN).balanceOf(COLLECTOR));
      uint256 liquidity = pool.getVirtualUnderlyingBalance(GHO);
      if (Math.min(aTokens, liquidity) >= amount) return FUNDING_A_TOKEN;
    }

    uint256 withdrawable = IERC4626(FUNDING_VAULT).maxWithdraw(COLLECTOR);
    if (_aboveFloor(FUNDING_VAULT, withdrawable) >= amount) return FUNDING_VAULT;

    return address(0);
  }

  /// @dev Returns the part of a balance of the Collector above the floor of its source.
  /// @param source The address of the source.
  /// @param balance The balance of the Collector, in GHO.
  /// @return The amount of GHO, zero if the balance is below the floor.
  function _aboveFloor(address source, uint256 balance) internal view returns (uint256) {
    uint256 floor = _collectorFloors[source];
    return balance > floor ? balance - floor : 0;
  }

  /// @dev Returns the yield sGHO owes over a number of days, rounded down:
  /// `(totalAssets * targetRate * numDays) / (10_000 * 365)`.
  /// @param totalAssets The amount of GHO sGHO owes.
  /// @param targetRate The annual rate of sGHO, in basis points.
  /// @param numDays The number of days.
  /// @return The amount of GHO.
  function _yield(
    uint256 totalAssets,
    uint256 targetRate,
    uint256 numDays
  ) internal pure returns (uint256) {
    return (totalAssets * targetRate * numDays) / (PERCENTAGE_FACTOR * DAYS_PER_YEAR);
  }
}
