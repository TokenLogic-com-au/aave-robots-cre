// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import {IExecutor} from './IExecutor.sol';

/// @title IExecutorBase
/// @author Aave Labs
/// @notice What every executor shares: the router it takes payloads from.
interface IExecutorBase is IExecutor {
  /// @notice Thrown when a required address is the zero address.
  error ZeroAddress();

  /// @notice Thrown when `execute` is not called by the router.
  error InvalidSender(address sender);

  /// @notice The router allowed to call `execute`.
  function ROUTER() external view returns (address);
}
