// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.0;

/// @title IPoolExposureSteward
/// @author TokenLogic
/// @notice The functions of the Aave PoolExposureSteward available to its guardian.
/// @dev Subset of `IPoolExposureSteward` in aave-stewards-dao, at commit 3778b00 of its `aave-v4`
/// branch: the functions of its owner and its views are left out. Every action starts and ends on
/// the Collector, and only reaches pools and TokenizationSpokes approved on the steward.
interface IPoolExposureSteward {
  /// @notice Deposits an amount of a reserve from the Collector into an Aave V3 Pool.
  /// @param pool The address of the V3 Pool.
  /// @param reserve The address of the reserve.
  /// @param amount The amount to deposit.
  function depositV3(address pool, address reserve, uint256 amount) external;

  /// @notice Deposits an amount of underlying from the Collector into an Aave V4 TokenizationSpoke.
  /// @param tokenizationSpoke The address of the TokenizationSpoke.
  /// @param amount The amount to deposit, `type(uint256).max` for the full Collector balance.
  /// @return The amount of shares minted to the Collector.
  function depositV4(address tokenizationSpoke, uint256 amount) external returns (uint256);

  /// @notice Withdraws an amount of a reserve from an Aave V2 Pool to the Collector.
  /// @param pool The address of the V2 Pool.
  /// @param reserve The address of the reserve.
  /// @param amount The amount to withdraw.
  function withdrawV2(address pool, address reserve, uint256 amount) external;

  /// @notice Withdraws an amount of underlying from an Aave V3 Pool to the Collector.
  /// @param pool The address of the V3 Pool.
  /// @param underlying The address of the underlying.
  /// @param amount The amount to withdraw.
  function withdrawV3(address pool, address underlying, uint256 amount) external;

  /// @notice Withdraws an amount of underlying from an Aave V4 TokenizationSpoke to the Collector.
  /// @param tokenizationSpoke The address of the TokenizationSpoke.
  /// @param amount The amount to withdraw, `type(uint256).max` for the maximum withdrawable.
  /// @return The amount of underlying withdrawn.
  function withdrawV4(address tokenizationSpoke, uint256 amount) external returns (uint256);

  /// @notice Migrates an amount of a reserve from an Aave V2 Pool to an Aave V3 Pool.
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
  /// @param fromTokenizationSpoke The address of the origin TokenizationSpoke.
  /// @param toTokenizationSpoke The address of the destination TokenizationSpoke.
  /// @param amount The amount to migrate.
  /// @return The amount of shares minted to the Collector.
  function migrateBetweenV4(
    address fromTokenizationSpoke,
    address toTokenizationSpoke,
    uint256 amount
  ) external returns (uint256);

  /// @notice Updates the guardian of the steward.
  /// @dev Only callable by the owner or the guardian of the steward.
  /// @param newGuardian The address of the new guardian.
  function updateGuardian(address newGuardian) external;

  /// @notice Returns the guardian of the steward.
  /// @return The address of the guardian.
  function guardian() external view returns (address);
}
