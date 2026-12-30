// SPDX-License-Identifier: BUSL-1.1
pragma solidity 0.8.28;

import {OwnableWithGuardian} from 'solidity-utils/contracts/access-control/OwnableWithGuardian.sol';
import {ITokenizationSpoke} from 'aave-v4/spoke/interfaces/ITokenizationSpoke.sol';

import {ExecutorBase} from 'aave-cre/ExecutorBase.sol';

import {IPoolExposureExecutor} from './IPoolExposureExecutor.sol';
import {IPoolExposureSteward} from './IPoolExposureSteward.sol';

/// @title PoolExposureExecutor
/// @author TokenLogic
/// @notice Guardian of the Aave PoolExposureSteward, with an automated entry point and a manual one.
/// @dev The steward has a single guardian and no limits of its own, so this contract takes that
/// role and gives each caller its own entry point:
/// - The AutomationRouter, through `execute`: deposits and migrations into a newer version of the
///   protocol, bounded per underlying by a maximum amount and a cooldown. It cannot withdraw to the
///   Collector, move funds between instances of the same version or update the steward's guardian.
/// - The owner and the guardian of this contract: every steward action, with no limits. This is
///   also why the guardian can unpause the automation: it can already do by hand everything the
///   automation does.
/// The steward only moves Collector funds between the Collector and the pools it has approved, so
/// the limits bound how much exposure a compromised automation can shift, not a loss of funds.
/// A report sent before a pause can still execute after the automation is unpaused, until the max
/// report age of its route on the AutomationRouter elapses: keep the automation paused for at least
/// that long when a manual action must not be undone.
contract PoolExposureExecutor is IPoolExposureExecutor, ExecutorBase, OwnableWithGuardian {
  /// @inheritdoc IPoolExposureExecutor
  IPoolExposureSteward public immutable override STEWARD;

  uint40 internal _cooldown;
  bool internal _automationPaused;

  mapping(address underlying => uint256 maxAmount) internal _maxAmounts;
  mapping(address underlying => uint40 lastCallTimestamp) internal _lastAutomatedCalls;

  /// @param router_ The address of the AutomationRouter allowed to call `execute`.
  /// @param steward_ The address of the PoolExposureSteward.
  /// @param cooldown_ The minimum time between automated actions on the same underlying, in seconds.
  /// @param underlyings_ The underlyings the automation can use from deployment. Their maximum
  /// amount is `type(uint256).max`, so only the cooldown limits them until the owner sets one.
  /// @param initialOwner_ The address of the initial owner.
  /// @param initialGuardian_ The address of the initial guardian.
  constructor(
    address router_,
    address steward_,
    uint40 cooldown_,
    address[] memory underlyings_,
    address initialOwner_,
    address initialGuardian_
  ) ExecutorBase(router_) OwnableWithGuardian(initialOwner_, initialGuardian_) {
    require(steward_ != address(0) && initialGuardian_ != address(0), ZeroAddress());

    STEWARD = IPoolExposureSteward(steward_);
    _setCooldown(cooldown_);
    _setMaxAmounts(underlyings_, type(uint256).max);
  }

  /// @inheritdoc IPoolExposureExecutor
  function depositV3(address pool, address reserve, uint256 amount) external onlyOwnerOrGuardian {
    STEWARD.depositV3(pool, reserve, amount);
  }

  /// @inheritdoc IPoolExposureExecutor
  function depositV4(
    address tokenizationSpoke,
    uint256 amount
  ) external onlyOwnerOrGuardian returns (uint256) {
    return STEWARD.depositV4(tokenizationSpoke, amount);
  }

  /// @inheritdoc IPoolExposureExecutor
  function withdrawV2(address pool, address reserve, uint256 amount) external onlyOwnerOrGuardian {
    STEWARD.withdrawV2(pool, reserve, amount);
  }

  /// @inheritdoc IPoolExposureExecutor
  function withdrawV3(
    address pool,
    address underlying,
    uint256 amount
  ) external onlyOwnerOrGuardian {
    STEWARD.withdrawV3(pool, underlying, amount);
  }

  /// @inheritdoc IPoolExposureExecutor
  function withdrawV4(
    address tokenizationSpoke,
    uint256 amount
  ) external onlyOwnerOrGuardian returns (uint256) {
    return STEWARD.withdrawV4(tokenizationSpoke, amount);
  }

  /// @inheritdoc IPoolExposureExecutor
  function migrateV2toV3(
    address v2Pool,
    address v3Pool,
    address underlying,
    uint256 amount
  ) external onlyOwnerOrGuardian {
    STEWARD.migrateV2toV3(v2Pool, v3Pool, underlying, amount);
  }

  /// @inheritdoc IPoolExposureExecutor
  function migrateBetweenV3(
    address fromPool,
    address toPool,
    address underlying,
    uint256 amount
  ) external onlyOwnerOrGuardian {
    STEWARD.migrateBetweenV3(fromPool, toPool, underlying, amount);
  }

  /// @inheritdoc IPoolExposureExecutor
  function migrateV2toV4(
    address v2Pool,
    address tokenizationSpoke,
    uint256 amount
  ) external onlyOwnerOrGuardian returns (uint256) {
    return STEWARD.migrateV2toV4(v2Pool, tokenizationSpoke, amount);
  }

  /// @inheritdoc IPoolExposureExecutor
  function migrateV3toV4(
    address v3Pool,
    address tokenizationSpoke,
    uint256 amount
  ) external onlyOwnerOrGuardian returns (uint256) {
    return STEWARD.migrateV3toV4(v3Pool, tokenizationSpoke, amount);
  }

  /// @inheritdoc IPoolExposureExecutor
  function migrateBetweenV4(
    address fromTokenizationSpoke,
    address toTokenizationSpoke,
    uint256 amount
  ) external onlyOwnerOrGuardian returns (uint256) {
    return STEWARD.migrateBetweenV4(fromTokenizationSpoke, toTokenizationSpoke, amount);
  }

  /// @inheritdoc IPoolExposureExecutor
  function updateStewardGuardian(address newGuardian) external onlyOwnerOrGuardian {
    require(newGuardian != address(0), ZeroAddress());

    STEWARD.updateGuardian(newGuardian);
  }

  /// @inheritdoc IPoolExposureExecutor
  function pauseAutomation() external onlyOwnerOrGuardian {
    _setAutomationPaused(true);
  }

  /// @inheritdoc IPoolExposureExecutor
  function unpauseAutomation() external onlyOwnerOrGuardian {
    _setAutomationPaused(false);
  }

  /// @inheritdoc IPoolExposureExecutor
  function setMaxAmounts(address[] calldata underlyings, uint256 maxAmount) external onlyOwner {
    _setMaxAmounts(underlyings, maxAmount);
  }

  /// @inheritdoc IPoolExposureExecutor
  function setCooldown(uint40 cooldown) external onlyOwner {
    _setCooldown(cooldown);
  }

  /// @inheritdoc IPoolExposureExecutor
  function getMaxAmount(address underlying) external view returns (uint256) {
    return _maxAmounts[underlying];
  }

  /// @inheritdoc IPoolExposureExecutor
  function getLastAutomatedCall(address underlying) external view returns (uint40) {
    return _lastAutomatedCalls[underlying];
  }

  /// @inheritdoc IPoolExposureExecutor
  function getCooldown() external view returns (uint40) {
    return _cooldown;
  }

  /// @inheritdoc IPoolExposureExecutor
  function isAutomationPaused() external view returns (bool) {
    return _automationPaused;
  }

  /// @dev Executes the actions of a report. Any action that fails reverts all of them.
  /// @param payload The payload of the report: `abi.encode(AutomatedCall[] calls)`.
  function _execute(bytes calldata payload) internal override {
    require(!_automationPaused, AutomationIsPaused());

    AutomatedCall[] memory calls = abi.decode(payload, (AutomatedCall[]));
    require(calls.length != 0, NothingToExecute());

    for (uint256 i = 0; i < calls.length; i++) {
      AutomatedCall memory call = calls[i];
      Action action = call.action;

      // The steward takes the underlying of a V4 action from the TokenizationSpoke, so the limits
      // must apply to that same underlying and not to the one in the payload.
      address underlying = action == Action.DepositV3 || action == Action.MigrateV2ToV3
        ? call.underlying
        : ITokenizationSpoke(call.destination).asset();

      _useLimits(underlying, call.amount);

      if (action == Action.DepositV3) {
        STEWARD.depositV3(call.destination, underlying, call.amount);
      } else if (action == Action.DepositV4) {
        STEWARD.depositV4(call.destination, call.amount);
      } else if (action == Action.MigrateV2ToV3) {
        STEWARD.migrateV2toV3(call.source, call.destination, underlying, call.amount);
      } else if (action == Action.MigrateV2ToV4) {
        STEWARD.migrateV2toV4(call.source, call.destination, call.amount);
      } else if (action == Action.MigrateV3ToV4) {
        STEWARD.migrateV3toV4(call.source, call.destination, call.amount);
      } else {
        // Not reachable while every `Action` has a branch above: decoding the payload already
        // reverts on a value outside the enum. Kept so that a new `Action` cannot go unhandled.
        revert InvalidAction();
      }

      emit AutomatedCallExecuted(action, underlying, call.source, call.destination, call.amount);
    }
  }

  /// @dev Reverts if an automated action exceeds the limits of the underlying, and starts its
  /// cooldown otherwise.
  /// @param underlying The address of the underlying.
  /// @param amount The amount of underlying requested.
  function _useLimits(address underlying, uint256 amount) internal {
    uint256 maxAmount = _maxAmounts[underlying];
    require(amount != 0 && amount <= maxAmount, InvalidAmount(underlying, amount, maxAmount));

    uint256 availableAt = uint256(_lastAutomatedCalls[underlying]) + _cooldown;
    require(block.timestamp >= availableAt, CooldownNotElapsed(underlying, availableAt));

    _lastAutomatedCalls[underlying] = uint40(block.timestamp);
  }

  /// @dev Updates the pause state of the automation.
  /// @param paused True to pause the automation, false to unpause it.
  function _setAutomationPaused(bool paused) internal {
    require(_automationPaused != paused, StateUnchanged());

    _automationPaused = paused;

    emit AutomationPaused(paused);
  }

  /// @dev Updates the maximum automated amount of each underlying.
  /// @param underlyings The addresses of the underlyings.
  /// @param maxAmount The maximum amount per automated action.
  function _setMaxAmounts(address[] memory underlyings, uint256 maxAmount) internal {
    for (uint256 i = 0; i < underlyings.length; i++) {
      require(underlyings[i] != address(0), ZeroAddress());

      _maxAmounts[underlyings[i]] = maxAmount;

      emit MaxAmountSet(underlyings[i], maxAmount);
    }
  }

  /// @dev Updates the cooldown.
  /// @param cooldown The cooldown, in seconds.
  function _setCooldown(uint40 cooldown) internal {
    _cooldown = cooldown;

    emit CooldownSet(cooldown);
  }
}
