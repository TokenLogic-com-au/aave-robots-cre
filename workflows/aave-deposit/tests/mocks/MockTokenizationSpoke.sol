// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

/// @dev The one read the executor makes on a TokenizationSpoke.
contract MockTokenizationSpoke {
  address public asset;

  constructor(address asset_) {
    asset = asset_;
  }
}
