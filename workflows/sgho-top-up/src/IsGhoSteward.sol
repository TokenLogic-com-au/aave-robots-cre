// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.0;

/// @title IsGhoSteward
/// @notice The funding functions and views of the sGhoSteward the executor uses.
/// @dev Subset of `IsGhoSteward` in gho-origin, as deployed on Ethereum at
/// 0x3F3af17Ca524c80dc54bd8Fd8EF8184C90F41AE6.
/// https://github.com/aave-dao/gho-origin/blob/main/src/contracts/misc/interfaces/IsGhoSteward.sol
interface IsGhoSteward {
  /// @notice Funds sGHO with GHO held by the Collector.
  /// @param ghoAmount The amount of GHO.
  function fundSGho(uint256 ghoAmount) external;

  /// @notice Funds sGHO with GHO withdrawn from a GHO aToken held by the Collector.
  /// @param aToken The address of the aToken.
  /// @param ghoAmount The amount of GHO.
  function fundSGhoFromAToken(address aToken, uint256 ghoAmount) external;

  /// @notice Funds sGHO with GHO withdrawn from a GHO vault whose shares the Collector holds.
  /// @param vault The address of the vault.
  /// @param ghoAmount The amount of GHO.
  function fundSGhoFromVault(address vault, uint256 ghoAmount) external;

  /// @notice Returns the maximum amount of a funding.
  /// @return The amount of GHO.
  function getMaxFundingAmount() external view returns (uint256);

  /// @notice Returns the timestamp of the last funding, by any funding manager.
  /// @return The timestamp, in seconds.
  function getLastFundingTimestamp() external view returns (uint256);

  /// @notice Returns the minimum time between two fundings.
  /// @return The delay, in seconds.
  function MINIMUM_FUNDING_DELAY() external view returns (uint256);

  /// @notice Returns the role allowed to fund sGHO.
  /// @return The role.
  function FUNDING_MANAGER_ROLE() external view returns (bytes32);

  /// @notice Returns the Collector.
  /// @return The address of the Collector.
  function COLLECTOR() external view returns (address);

  /// @notice Returns sGHO.
  /// @return The address of sGHO.
  function SGHO() external view returns (address);

  /// @notice Returns GHO.
  /// @return The address of GHO.
  function GHO() external view returns (address);
}
