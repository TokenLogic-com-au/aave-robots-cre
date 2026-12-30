// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {IERC20} from 'openzeppelin-contracts/contracts/token/ERC20/IERC20.sol';
import {IERC4626} from 'openzeppelin-contracts/contracts/interfaces/IERC4626.sol';
import {Math} from 'openzeppelin-contracts/contracts/utils/math/Math.sol';
import {PercentageMath} from 'aave-v3-origin/contracts/protocol/libraries/math/PercentageMath.sol';

import {ExecutorBase} from 'aave-cre/ExecutorBase.sol';
import {ISGhoTopUpExecutor} from './ISGhoTopUpExecutor.sol';
import {IsGho, IsGhoSteward} from './IsGhoSteward.sol';

/// @title SGhoTopUpExecutor
/// @author TokenLogic
/// @notice Tops sGHO up to what it owes plus `BUFFER_DAYS` of yield, with Collector funds sent
/// through the sGhoSteward, every `FUNDING_INTERVAL` or as soon as it holds less than
/// `MIN_BUFFER_DAYS` of yield. Runs the requests the `AutomationRouter` passes on.
/// @dev Holds `FUNDING_MANAGER_ROLE` on the steward and nothing else. The steward enforces the
/// role, one funding per `MINIMUM_FUNDING_DELAY` and its maximum funding amount. Changing the
/// configuration takes a new executor, granted the role and set on the route.
contract SGhoTopUpExecutor is ExecutorBase, ISGhoTopUpExecutor {
  uint256 internal constant DAYS_PER_YEAR = 365;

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

  /// @param router_ The router allowed to call `execute`.
  /// @param steward_ The sGhoSteward this executor holds `FUNDING_MANAGER_ROLE` on.
  /// @param bufferDays_ Days of yield sGHO is topped up with.
  /// @param fundingAToken_ The Collector aToken tried after plain GHO, or zero.
  /// @param fundingVault_ The Collector vault tried after the aToken, or zero.
  constructor(
    address router_,
    address steward_,
    uint256 bufferDays_,
    address fundingAToken_,
    address fundingVault_
  ) ExecutorBase(router_) {
    require(steward_ != address(0), ZeroAddress());
    require(
      bufferDays_ > MIN_BUFFER_DAYS && bufferDays_ <= MAX_BUFFER_DAYS,
      InvalidBufferDays(bufferDays_)
    );

    STEWARD = steward_;
    SGHO = IsGhoSteward(steward_).SGHO();
    GHO = IsGhoSteward(steward_).GHO();
    COLLECTOR = IsGhoSteward(steward_).COLLECTOR();
    BUFFER_DAYS = bufferDays_;
    FUNDING_A_TOKEN = fundingAToken_;
    FUNDING_VAULT = fundingVault_;
  }

  /// @dev The request is built at a finalized block and can arrive late. The pause, the gap and
  /// the schedule are checked again here and the amount is capped at the gap, so it cannot
  /// overfund.
  function _execute(bytes calldata payload) internal override {
    FundingRequest memory request = abi.decode(payload, (FundingRequest));
    address source = _sourceOf(request.fundingType);
    require(
      source != address(0) && request.fundingAddress == source,
      InvalidFundingSource(request.fundingType, request.fundingAddress)
    );

    require(!IsGho(SGHO).paused(), SGhoPaused());
    TopUp memory topUp = _gap();
    uint256 amount = Math.min(request.amount, topUp.gap);
    require(amount != 0, NoGap());
    require(_isDue(topUp), NotDue());

    if (request.fundingType == FundingType.GHO) {
      IsGhoSteward(STEWARD).fundSGho(amount);
    } else if (request.fundingType == FundingType.A_TOKEN) {
      IsGhoSteward(STEWARD).fundSGhoFromAToken(source, amount);
    } else {
      IsGhoSteward(STEWARD).fundSGhoFromVault(source, amount);
    }
  }

  /// @inheritdoc ISGhoTopUpExecutor
  function checkUpkeep(bytes calldata) external view returns (bool, bytes memory) {
    TopUp memory topUp = _getTopUp();
    if (topUp.status != Status.READY) return (false, '');
    return (
      true,
      abi.encode(
        FundingRequest({
          fundingType: topUp.fundingType,
          fundingAddress: topUp.fundingAddress,
          amount: topUp.amount
        })
      )
    );
  }

  /// @inheritdoc ISGhoTopUpExecutor
  function getTopUp() external view returns (TopUp memory) {
    return _getTopUp();
  }

  /// @dev The checks run in the order of `Status`; the first that fails is reported.
  function _getTopUp() internal view returns (TopUp memory topUp) {
    topUp = _gap();
    topUp.maxFundingAmount = IsGhoSteward(STEWARD).getMaxFundingAmount();
    topUp.amount = Math.min(topUp.gap, topUp.maxFundingAmount);

    if (IsGho(SGHO).paused()) {
      topUp.status = Status.PAUSED;
    } else if (topUp.gap == 0) {
      topUp.status = Status.NO_GAP;
    } else if (topUp.maxFundingAmount == 0) {
      topUp.status = Status.FUNDING_DISABLED;
    } else if (
      block.timestamp < topUp.lastFundingTimestamp + IsGhoSteward(STEWARD).MINIMUM_FUNDING_DELAY()
    ) {
      topUp.status = Status.FUNDING_DELAY;
    } else if (!_isDue(topUp)) {
      topUp.status = Status.NOT_DUE;
    } else {
      bool covered;
      (covered, topUp.fundingType, topUp.fundingAddress) = _pickSource(topUp.amount);
      if (!covered) topUp.status = Status.INSUFFICIENT_FUNDS;
    }
  }

  /// @dev `gap = max(0, totalAssets + buffer - ghoBalance)`.
  function _gap() internal view returns (TopUp memory topUp) {
    topUp.totalAssets = IsGho(SGHO).totalAssets();
    topUp.ghoBalance = IERC20(GHO).balanceOf(SGHO);
    topUp.targetRate = IsGho(SGHO).targetRate();
    topUp.buffer = _yield(topUp, BUFFER_DAYS);
    topUp.lastFundingTimestamp = IsGhoSteward(STEWARD).getLastFundingTimestamp();

    uint256 target = topUp.totalAssets + topUp.buffer;
    if (target > topUp.ghoBalance) topUp.gap = target - topUp.ghoBalance;
  }

  function _isDue(TopUp memory topUp) internal view returns (bool) {
    return
      block.timestamp >= topUp.lastFundingTimestamp + FUNDING_INTERVAL ||
      topUp.ghoBalance < topUp.totalAssets + _yield(topUp, MIN_BUFFER_DAYS);
  }

  /// @dev `totalAssets * targetRate / 10_000 * numDays / 365`.
  function _yield(TopUp memory topUp, uint256 numDays) internal pure returns (uint256) {
    return
      (topUp.totalAssets * topUp.targetRate * numDays) /
      (PercentageMath.PERCENTAGE_FACTOR * DAYS_PER_YEAR);
  }

  /// @dev The first source that covers the whole amount: plain GHO, the aToken, then the vault.
  /// The aToken also needs the pool to hold the GHO to withdraw.
  function _pickSource(uint256 amount) internal view returns (bool, FundingType, address) {
    if (IERC20(GHO).balanceOf(COLLECTOR) >= amount) return (true, FundingType.GHO, GHO);

    if (
      FUNDING_A_TOKEN != address(0) &&
      Math.min(
        IERC20(FUNDING_A_TOKEN).balanceOf(COLLECTOR),
        IERC20(GHO).balanceOf(FUNDING_A_TOKEN)
      ) >=
      amount
    ) {
      return (true, FundingType.A_TOKEN, FUNDING_A_TOKEN);
    }

    if (FUNDING_VAULT != address(0) && IERC4626(FUNDING_VAULT).maxWithdraw(COLLECTOR) >= amount) {
      return (true, FundingType.VAULT, FUNDING_VAULT);
    }

    return (false, FundingType.GHO, address(0));
  }

  function _sourceOf(FundingType fundingType) internal view returns (address) {
    if (fundingType == FundingType.GHO) return GHO;
    if (fundingType == FundingType.A_TOKEN) return FUNDING_A_TOKEN;
    return FUNDING_VAULT;
  }
}
