// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {OwnableWithGuardian} from 'solidity-utils/contracts/access-control/OwnableWithGuardian.sol';
import {IERC165} from 'openzeppelin-contracts/contracts/utils/introspection/IERC165.sol';

import {IIdDenylist} from './IIdDenylist.sol';

/// @title IdDenylist
/// @author Aave Labs
/// @notice Lets the owner or guardian exclude single ids from automation, e.g. a proposal the
/// robot should leave alone. Mixed into a `WorkflowsBase` robot next to its global switch.
/// @dev The denylist is not applied here: robots inheriting it MUST skip ids for which
/// `isIdDisabled(id)` holds in both `_checkUpkeep` and `_onReport`. Not a `WorkflowsBase`
/// itself so it combines with `GasCappedWorkflowsBase`; robots override `supportsInterface`
/// with both bases.
abstract contract IdDenylist is IERC165, OwnableWithGuardian, IIdDenylist {
  mapping(uint256 id => bool) internal _disabledIds;

  /// @inheritdoc IIdDenylist
  function enableId(uint256 id) external onlyOwner {
    require(_disabledIds[id], IdStatusUnchanged(id));
    _setIdDisabled(id, false);
  }

  /// @inheritdoc IIdDenylist
  function disableId(uint256 id) external onlyOwnerOrGuardian {
    require(!_disabledIds[id], IdStatusUnchanged(id));
    _setIdDisabled(id, true);
  }

  /// @inheritdoc IIdDenylist
  function isIdDisabled(uint256 id) public view returns (bool) {
    return _disabledIds[id];
  }

  /// @inheritdoc IERC165
  function supportsInterface(bytes4 interfaceId) public view virtual returns (bool) {
    return interfaceId == type(IIdDenylist).interfaceId;
  }

  function _setIdDisabled(uint256 id, bool disabled) internal {
    _disabledIds[id] = disabled;
    emit IdDisabled(id, disabled);
  }
}
