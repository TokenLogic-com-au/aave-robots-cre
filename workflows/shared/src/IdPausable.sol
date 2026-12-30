// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {OwnableWithGuardian} from 'solidity-utils/contracts/access-control/OwnableWithGuardian.sol';

import {IIdPausable} from './IIdPausable.sol';

/// @title IdPausable
/// @author TokenLogic
/// @notice Lets the owner or guardian pause single ids, e.g. a proposal the robot should leave
/// alone. Mixed into a `WorkflowsBase` robot next to its global pause.
/// @dev The pause is not applied here: robots inheriting it MUST skip ids for which
/// `isIdPaused(id)` holds in both `_checkUpkeep` and `_onReport`. Not a `WorkflowsBase` itself so
/// it combines with `GasCappedWorkflowsBase`.
abstract contract IdPausable is OwnableWithGuardian, IIdPausable {
  mapping(uint256 id => bool) internal _pausedIds;

  /// @inheritdoc IIdPausable
  function pauseId(uint256 id) external onlyOwnerOrGuardian {
    require(!_pausedIds[id], IdStateUnchanged(id));
    _setIdPaused(id, true);
  }

  /// @inheritdoc IIdPausable
  function unpauseId(uint256 id) external onlyOwner {
    require(_pausedIds[id], IdStateUnchanged(id));
    _setIdPaused(id, false);
  }

  /// @inheritdoc IIdPausable
  function isIdPaused(uint256 id) public view returns (bool) {
    return _pausedIds[id];
  }

  function _setIdPaused(uint256 id, bool paused) internal {
    _pausedIds[id] = paused;
    emit IdPaused(id, paused);
  }
}
