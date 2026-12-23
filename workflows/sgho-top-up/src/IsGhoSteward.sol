// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

/// @title IsGho
/// @notice The part of gho-origin's `IsGho` the robot reads, plus the ERC4626 and Pausable views.
/// @dev https://github.com/aave-dao/gho-origin/blob/main/src/contracts/sgho/interfaces/IsGho.sol
interface IsGho {
  function totalAssets() external view returns (uint256);

  /// @dev Annual rate in basis points.
  function targetRate() external view returns (uint16);

  function paused() external view returns (bool);
}

/// @title IsGhoSteward
/// @notice The funding part of gho-origin's `IsGhoSteward`.
/// @dev https://github.com/aave-dao/gho-origin/blob/main/src/contracts/misc/interfaces/IsGhoSteward.sol
interface IsGhoSteward {
  function fundSGho(uint256 ghoAmount) external;

  function fundSGhoFromAToken(address aToken, uint256 ghoAmount) external;

  function fundSGhoFromVault(address vault, uint256 ghoAmount) external;

  function getMaxFundingAmount() external view returns (uint256);

  function getLastFundingTimestamp() external view returns (uint256);

  function MINIMUM_FUNDING_DELAY() external view returns (uint256);

  function FUNDING_MANAGER_ROLE() external view returns (bytes32);

  function COLLECTOR() external view returns (address);

  function SGHO() external view returns (address);

  function GHO() external view returns (address);
}
