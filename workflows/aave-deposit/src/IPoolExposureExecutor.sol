// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.0;

import {IExecutorBase} from 'aave-cre/IExecutorBase.sol';

import {IPoolExposureSteward} from './IPoolExposureSteward.sol';

/// @title IPoolExposureExecutor
/// @author TokenLogic
/// @notice Guardian of the Aave PoolExposureSteward, with an automated entry point and a manual one.
/// @dev The automated entry point is `execute`, only callable by the AutomationRouter. Its payload is
/// `abi.encode(AutomatedCall[] calls)`. It is limited to deposits and to migrations into a newer
/// version of the protocol, each bounded per underlying by a maximum amount and a cooldown.
/// The manual entry point is every other steward function, only callable by the owner or the
/// guardian of this contract, with no limits.
interface IPoolExposureExecutor is IExecutorBase {
  /// @notice The steward actions available to the automation.
  enum Action {
    DepositV3,
    DepositV4,
    MigrateV2ToV3,
    MigrateV2ToV4,
    MigrateV3ToV4
  }

  /// @notice A steward action requested by the automation.
  /// @param action The action to execute.
  /// @param source The address of the Pool to migrate from. Not used by deposits.
  /// @param destination The address of the V3 Pool or V4 TokenizationSpoke to deposit into.
  /// @param underlying The address of the underlying. Not used when the destination is a
  /// TokenizationSpoke, whose own underlying applies.
  /// @param amount The amount of underlying.
  struct AutomatedCall {
    Action action;
    address source;
    address destination;
    address underlying;
    uint256 amount;
  }

  /// @notice Emitted when the automation executes a steward action.
  /// @param action The action executed.
  /// @param underlying The address of the underlying.
  /// @param source The address of the Pool migrated from, zero for deposits.
  /// @param destination The address of the V3 Pool or V4 TokenizationSpoke deposited into.
  /// @param amount The amount of underlying requested.
  event AutomatedCallExecuted(
    Action indexed action,
    address indexed underlying,
    address source,
    address destination,
    uint256 amount
  );

  /// @notice Emitted when the maximum automated amount of an underlying is set.
  /// @param underlying The address of the underlying.
  /// @param maxAmount The maximum amount per automated action.
  event MaxAmountSet(address indexed underlying, uint256 maxAmount);

  /// @notice Emitted when the cooldown is set.
  /// @param cooldown The minimum time between automated actions on the same underlying, in seconds.
  event CooldownSet(uint40 cooldown);

  /// @notice Emitted when the automation is paused or unpaused.
  /// @param paused True if the automation is paused, false if not.
  event AutomationPaused(bool paused);

  /// @notice Thrown when the payload contains no action.
  error NothingToExecute();

  /// @notice Thrown when an automated action is not one the automation can execute.
  error InvalidAction();

  /// @notice Thrown when the automation is paused.
  error AutomationIsPaused();

  /// @notice Thrown when an automated amount is zero or above the maximum of the underlying.
  /// @param underlying The address of the underlying.
  /// @param amount The amount requested.
  /// @param maxAmount The maximum amount per automated action.
  error InvalidAmount(address underlying, uint256 amount, uint256 maxAmount);

  /// @notice Thrown when the cooldown of an underlying has not elapsed.
  /// @param underlying The address of the underlying.
  /// @param availableAt The timestamp from which the underlying can be automated again.
  error CooldownNotElapsed(address underlying, uint256 availableAt);

  /// @notice Thrown when the automation is already in the requested pause state.
  error StateUnchanged();

  /// @notice Deposits an amount of a reserve from the Collector into an Aave V3 Pool.
  /// @dev Only callable by the owner or the guardian.
  /// @param pool The address of the V3 Pool.
  /// @param reserve The address of the reserve.
  /// @param amount The amount to deposit.
  function depositV3(address pool, address reserve, uint256 amount) external;

  /// @notice Deposits an amount of underlying from the Collector into an Aave V4 TokenizationSpoke.
  /// @dev Only callable by the owner or the guardian.
  /// @param tokenizationSpoke The address of the TokenizationSpoke.
  /// @param amount The amount to deposit, `type(uint256).max` for the full Collector balance.
  /// @return The amount of shares minted to the Collector.
  function depositV4(address tokenizationSpoke, uint256 amount) external returns (uint256);

  /// @notice Withdraws an amount of a reserve from an Aave V2 Pool to the Collector.
  /// @dev Only callable by the owner or the guardian.
  /// @param pool The address of the V2 Pool.
  /// @param reserve The address of the reserve.
  /// @param amount The amount to withdraw.
  function withdrawV2(address pool, address reserve, uint256 amount) external;

  /// @notice Withdraws an amount of underlying from an Aave V3 Pool to the Collector.
  /// @dev Only callable by the owner or the guardian.
  /// @param pool The address of the V3 Pool.
  /// @param underlying The address of the underlying.
  /// @param amount The amount to withdraw.
  function withdrawV3(address pool, address underlying, uint256 amount) external;

  /// @notice Withdraws an amount of underlying from an Aave V4 TokenizationSpoke to the Collector.
  /// @dev Only callable by the owner or the guardian.
  /// @param tokenizationSpoke The address of the TokenizationSpoke.
  /// @param amount The amount to withdraw, `type(uint256).max` for the maximum withdrawable.
  /// @return The amount of underlying withdrawn.
  function withdrawV4(address tokenizationSpoke, uint256 amount) external returns (uint256);

  /// @notice Migrates an amount of a reserve from an Aave V2 Pool to an Aave V3 Pool.
  /// @dev Only callable by the owner or the guardian.
  /// @param v2Pool The address of the origin V2 Pool.
  /// @param v3Pool The address of the destination V3 Pool.
  /// @param underlying The address of the reserve.
  /// @param amount The amount to migrate.
  function migrateV2toV3(
    address v2Pool,
    address v3Pool,
    address underlying,
    uint256 amount
  ) external;

  /// @notice Migrates an amount of a reserve between two Aave V3 Pools.
  /// @dev Only callable by the owner or the guardian.
  /// @param fromPool The address of the origin V3 Pool.
  /// @param toPool The address of the destination V3 Pool.
  /// @param underlying The address of the reserve.
  /// @param amount The amount to migrate.
  function migrateBetweenV3(
    address fromPool,
    address toPool,
    address underlying,
    uint256 amount
  ) external;

  /// @notice Migrates an amount of underlying from an Aave V2 Pool to an Aave V4 TokenizationSpoke.
  /// @dev Only callable by the owner or the guardian.
  /// @param v2Pool The address of the origin V2 Pool.
  /// @param tokenizationSpoke The address of the destination TokenizationSpoke.
  /// @param amount The amount to migrate.
  /// @return The amount of shares minted to the Collector.
  function migrateV2toV4(
    address v2Pool,
    address tokenizationSpoke,
    uint256 amount
  ) external returns (uint256);

  /// @notice Migrates an amount of underlying from an Aave V3 Pool to an Aave V4 TokenizationSpoke.
  /// @dev Only callable by the owner or the guardian.
  /// @param v3Pool The address of the origin V3 Pool.
  /// @param tokenizationSpoke The address of the destination TokenizationSpoke.
  /// @param amount The amount to migrate.
  /// @return The amount of shares minted to the Collector.
  function migrateV3toV4(
    address v3Pool,
    address tokenizationSpoke,
    uint256 amount
  ) external returns (uint256);

  /// @notice Migrates an amount of underlying between two Aave V4 TokenizationSpokes of the same asset.
  /// @dev Only callable by the owner or the guardian.
  /// @param fromTokenizationSpoke The address of the origin TokenizationSpoke.
  /// @param toTokenizationSpoke The address of the destination TokenizationSpoke.
  /// @param amount The amount to migrate.
  /// @return The amount of shares minted to the Collector.
  function migrateBetweenV4(
    address fromTokenizationSpoke,
    address toTokenizationSpoke,
    uint256 amount
  ) external returns (uint256);

  /// @notice Updates the guardian of the steward, which removes this contract from that role.
  /// @dev Only callable by the owner or the guardian. Not reachable by the automation.
  /// @param newGuardian The address of the new guardian of the steward.
  function updateStewardGuardian(address newGuardian) external;

  /// @notice Pauses the automation, so that `execute` reverts.
  /// @dev Only callable by the owner or the guardian. Manual actions are not affected.
  function pauseAutomation() external;

  /// @notice Unpauses the automation.
  /// @dev Only callable by the owner or the guardian. A report sent before the pause can still
  /// execute after it, until the max report age of its route elapses.
  function unpauseAutomation() external;

  /// @notice Sets the maximum amount per automated action of a list of underlyings.
  /// @dev Only callable by the owner. Zero prevents the automation from using an underlying, and
  /// `type(uint256).max` lets it use the underlying with no maximum amount.
  /// @param underlyings The addresses of the underlyings.
  /// @param maxAmount The maximum amount per automated action, the same for every underlying.
  function setMaxAmounts(address[] calldata underlyings, uint256 maxAmount) external;

  /// @notice Sets the minimum time between automated actions on the same underlying.
  /// @dev Only callable by the owner.
  /// @param cooldown The cooldown, in seconds.
  function setCooldown(uint40 cooldown) external;

  /// @notice Returns the maximum amount of an underlying per automated action.
  /// @param underlying The address of the underlying.
  /// @return The maximum amount, zero if the automation cannot use the underlying.
  function getMaxAmount(address underlying) external view returns (uint256);

  /// @notice Returns the time of the last automated action on an underlying.
  /// @param underlying The address of the underlying.
  /// @return The timestamp of the last automated action, zero if there was none.
  function getLastAutomatedCall(address underlying) external view returns (uint40);

  /// @notice Returns the minimum time between automated actions on the same underlying.
  /// @return The cooldown, in seconds.
  function getCooldown() external view returns (uint40);

  /// @notice Returns the pause status of the automation.
  /// @return True if the automation is paused, false if not.
  function isAutomationPaused() external view returns (bool);

  /// @notice Returns the PoolExposureSteward this contract is the guardian of.
  /// @return The address of the steward.
  function STEWARD() external view returns (IPoolExposureSteward);
}
