// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {IERC20} from 'openzeppelin-contracts/contracts/token/ERC20/IERC20.sol';
import {IERC4626} from 'openzeppelin-contracts/contracts/interfaces/IERC4626.sol';
import {Math} from 'openzeppelin-contracts/contracts/utils/math/Math.sol';
import {IPool} from 'aave-v3-origin/contracts/interfaces/IPool.sol';

import {ExecutorBase} from 'aave-cre/ExecutorBase.sol';
import {ISGhoTopUpExecutor} from './ISGhoTopUpExecutor.sol';
import {IsGho} from './IsGho.sol';
import {IsGhoSteward} from './IsGhoSteward.sol';
import {IATokenPool} from './IATokenPool.sol';

/// @title SGhoTopUpExecutor
/// @author TokenLogic
/// @notice Tops sGHO up to what it owes plus `BUFFER_DAYS` of yield, with Collector funds sent
/// through the sGhoSteward, every `FUNDING_INTERVAL` or as soon as it holds less than
/// `MIN_BUFFER_DAYS` of yield.
/// @dev Holds `FUNDING_MANAGER_ROLE` on the steward and nothing else. The amount and the source of
/// a top-up are computed here when the router calls `execute`: the payload of the report is
/// ignored, so the workflow can only trigger a top-up, not shape it. The steward enforces the
/// role, its minimum funding delay and its maximum funding amount. Changing the configuration
/// takes a new executor, granted the role and set on the route.
contract SGhoTopUpExecutor is ExecutorBase, ISGhoTopUpExecutor {
  /// @dev The number of days the annual rate of sGHO is spread over.
  uint256 internal constant DAYS_PER_YEAR = 365;

  /// @dev The denominator of the target rate of sGHO, in basis points.
  uint256 internal constant PERCENTAGE_FACTOR = 100_00;

  /// @inheritdoc ISGhoTopUpExecutor
  uint256 public constant override MIN_BUFFER_DAYS = 2;

  /// @inheritdoc ISGhoTopUpExecutor
  uint256 public constant override MAX_BUFFER_DAYS = 7;

  /// @inheritdoc ISGhoTopUpExecutor
  uint256 public constant override FUNDING_INTERVAL = 4 days;

  /// @inheritdoc ISGhoTopUpExecutor
  address public immutable override STEWARD;

  /// @inheritdoc ISGhoTopUpExecutor
  address public immutable override SGHO;

  /// @inheritdoc ISGhoTopUpExecutor
  address public immutable override GHO;

  /// @inheritdoc ISGhoTopUpExecutor
  address public immutable override COLLECTOR;

  /// @inheritdoc ISGhoTopUpExecutor
  uint256 public immutable override BUFFER_DAYS;

  /// @inheritdoc ISGhoTopUpExecutor
  address public immutable override FUNDING_A_TOKEN;

  /// @inheritdoc ISGhoTopUpExecutor
  address public immutable override FUNDING_VAULT;

  /// @param router_ The address of the router allowed to call `execute`.
  /// @param steward_ The address of the sGhoSteward the executor holds `FUNDING_MANAGER_ROLE` on.
  /// @param bufferDays_ The number of days of yield sGHO is topped up with. It must be greater
  /// than `MIN_BUFFER_DAYS`, so that a top-up leaves sGHO above the level that triggers the next
  /// one, and at most `MAX_BUFFER_DAYS`.
  /// @param fundingAToken_ The address of the Collector aToken used when its GHO does not cover a
  /// top-up. It must be the GHO aToken of its pool.
  /// @param fundingVault_ The address of the Collector vault used when neither its GHO nor the
  /// aToken covers a top-up. It must be a GHO vault other than sGHO.
  constructor(
    address router_,
    address steward_,
    uint256 bufferDays_,
    address fundingAToken_,
    address fundingVault_
  ) ExecutorBase(router_) {
    require(
      steward_ != address(0) && fundingAToken_ != address(0) && fundingVault_ != address(0),
      ZeroAddress()
    );
    require(bufferDays_ > MIN_BUFFER_DAYS && bufferDays_ <= MAX_BUFFER_DAYS, InvalidBufferDays());

    address sGho = IsGhoSteward(steward_).SGHO();
    address gho = IsGhoSteward(steward_).GHO();
    // The checks the steward makes on a funding source, made here so that a wrong one fails the
    // deployment and not every top-up.
    require(
      IPool(IATokenPool(fundingAToken_).POOL()).getReserveAToken(gho) == fundingAToken_,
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
    BUFFER_DAYS = bufferDays_;
    FUNDING_A_TOKEN = fundingAToken_;
    FUNDING_VAULT = fundingVault_;
  }

  /// @inheritdoc ISGhoTopUpExecutor
  function getTopUp()
    external
    view
    returns (uint256 amount, FundingType fundingType, address source)
  {
    return _getTopUp();
  }

  /// @dev Funds sGHO with the top-up due at execution. The payload is ignored.
  function _execute(bytes calldata) internal override {
    (uint256 amount, FundingType fundingType, address source) = _getTopUp();
    require(amount != 0, NoTopUpDue());
    require(source != address(0), InsufficientFunds());

    if (fundingType == FundingType.GHO) {
      IsGhoSteward(STEWARD).fundSGho(amount);
    } else if (fundingType == FundingType.A_TOKEN) {
      IsGhoSteward(STEWARD).fundSGhoFromAToken(source, amount);
    } else if (fundingType == FundingType.VAULT) {
      IsGhoSteward(STEWARD).fundSGhoFromVault(source, amount);
    }
  }

  /// @dev Returns the top-up due now and the source that covers it.
  /// @return amount The amount of GHO to fund sGHO with, zero if no top-up is due.
  /// @return fundingType The type of the source.
  /// @return source The address of the source, zero if no source covers the amount.
  function _getTopUp()
    internal
    view
    returns (uint256 amount, FundingType fundingType, address source)
  {
    if (IsGho(SGHO).paused()) return (0, FundingType.GHO, address(0));

    uint256 totalAssets = IsGho(SGHO).totalAssets();
    uint256 ghoBalance = IERC20(GHO).balanceOf(SGHO);
    uint256 targetRate = IsGho(SGHO).targetRate();

    uint256 targetBalance = totalAssets + _yield(totalAssets, targetRate, BUFFER_DAYS);
    if (ghoBalance >= targetBalance) return (0, FundingType.GHO, address(0));

    uint256 lastFunding = IsGhoSteward(STEWARD).getLastFundingTimestamp();
    if (block.timestamp < lastFunding + IsGhoSteward(STEWARD).MINIMUM_FUNDING_DELAY()) {
      return (0, FundingType.GHO, address(0));
    }
    // Due every `FUNDING_INTERVAL`, or earlier once sGHO holds less than `MIN_BUFFER_DAYS` of yield.
    if (
      block.timestamp < lastFunding + FUNDING_INTERVAL &&
      ghoBalance >= totalAssets + _yield(totalAssets, targetRate, MIN_BUFFER_DAYS)
    ) {
      return (0, FundingType.GHO, address(0));
    }

    amount = Math.min(targetBalance - ghoBalance, IsGhoSteward(STEWARD).getMaxFundingAmount());
    if (amount == 0) return (0, FundingType.GHO, address(0));

    (fundingType, source) = _getSource(amount);
  }

  /// @dev Returns the first source that covers the whole amount: the GHO of the Collector, its
  /// aToken, then its vault. Sources are not combined, as the steward funds from one at a time.
  /// @param amount The amount of GHO to cover.
  /// @return The type of the source.
  /// @return The address of the source, zero if none covers the amount.
  function _getSource(uint256 amount) internal view returns (FundingType, address) {
    if (IERC20(GHO).balanceOf(COLLECTOR) >= amount) return (FundingType.GHO, GHO);

    // The aToken is withdrawn from its pool, which must have the GHO available.
    uint256 liquidity = IPool(IATokenPool(FUNDING_A_TOKEN).POOL()).getVirtualUnderlyingBalance(GHO);
    if (Math.min(IERC20(FUNDING_A_TOKEN).balanceOf(COLLECTOR), liquidity) >= amount) {
      return (FundingType.A_TOKEN, FUNDING_A_TOKEN);
    }

    if (IERC4626(FUNDING_VAULT).maxWithdraw(COLLECTOR) >= amount) {
      return (FundingType.VAULT, FUNDING_VAULT);
    }

    return (FundingType.GHO, address(0));
  }

  /// @dev Returns the yield sGHO owes over a number of days, rounded down:
  /// `(totalAssets * targetRate * numDays) / (100_00 * 365)`.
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
