// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {IPoolExposureSteward} from '../../src/IPoolExposureSteward.sol';

/// @dev Records the calldata and the caller of every call, and returns `result` from the V4 actions.
contract MockPoolExposureSteward is IPoolExposureSteward {
  address public guardian;
  uint256 public result;
  bool public reverts;

  bytes[] internal _calls;
  address[] internal _callers;

  constructor(address guardian_) {
    guardian = guardian_;
  }

  function setResult(uint256 result_) external {
    result = result_;
  }

  function setReverts(bool reverts_) external {
    reverts = reverts_;
  }

  function depositV3(address, address, uint256) external {
    _record();
  }

  function depositV4(address, uint256) external returns (uint256) {
    return _record();
  }

  function withdrawV2(address, address, uint256) external {
    _record();
  }

  function withdrawV3(address, address, uint256) external {
    _record();
  }

  function withdrawV4(address, uint256) external returns (uint256) {
    return _record();
  }

  function migrateV2toV3(address, address, address, uint256) external {
    _record();
  }

  function migrateBetweenV3(address, address, address, uint256) external {
    _record();
  }

  function migrateV2toV4(address, address, uint256) external returns (uint256) {
    return _record();
  }

  function migrateV3toV4(address, address, uint256) external returns (uint256) {
    return _record();
  }

  function migrateBetweenV4(address, address, uint256) external returns (uint256) {
    return _record();
  }

  function updateGuardian(address newGuardian) external {
    _record();
    guardian = newGuardian;
  }

  function callCount() external view returns (uint256) {
    return _calls.length;
  }

  function callAt(uint256 index) external view returns (bytes memory) {
    return _calls[index];
  }

  function callerAt(uint256 index) external view returns (address) {
    return _callers[index];
  }

  function _record() internal returns (uint256) {
    require(!reverts, 'steward reverted');
    _calls.push(msg.data);
    _callers.push(msg.sender);
    return result;
  }
}
