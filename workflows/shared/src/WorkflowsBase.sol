// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {OwnableWithGuardian} from 'solidity-utils/contracts/access-control/OwnableWithGuardian.sol';
import {IWithGuardian} from 'solidity-utils/contracts/access-control/interfaces/IWithGuardian.sol';
import {Rescuable} from 'solidity-utils/contracts/utils/Rescuable.sol';
import {RescuableBase} from 'solidity-utils/contracts/utils/RescuableBase.sol';
import {IRescuable} from 'solidity-utils/contracts/utils/interfaces/IRescuable.sol';
import {IRescuableBase} from 'solidity-utils/contracts/utils/interfaces/IRescuableBase.sol';
import {IERC165} from 'openzeppelin-contracts/contracts/utils/introspection/IERC165.sol';

import {IReceiver} from './IReceiver.sol';
import {IAaveCREReceiver} from './IAaveCREReceiver.sol';
import {IWorkflowsBase} from './IWorkflowsBase.sol';

/// @title WorkflowsBase
/// @author TokenLogic
/// @notice Base contract of the Aave CRE robots the forwarder calls directly: owner / guardian
/// access control, token rescue by the owner, ERC165 and the global automation pause.
/// @dev Robots implement `_onReport` and `_checkUpkeep`. The pause is applied here rather
/// than by each robot so that none can forget it.
abstract contract WorkflowsBase is IWorkflowsBase, OwnableWithGuardian, Rescuable {
  bool internal _automationPaused;

  /// @param initialOwner_ The address of the initial owner.
  /// @param initialGuardian_ The address of the initial guardian.
  constructor(
    address initialOwner_,
    address initialGuardian_
  ) OwnableWithGuardian(initialOwner_, initialGuardian_) {}

  /// @inheritdoc IReceiver
  function onReport(bytes calldata metadata, bytes calldata report) external {
    require(!_automationPaused, AutomationIsPaused());
    _onReport(metadata, report);
  }

  /// @inheritdoc IAaveCREReceiver
  function checkUpkeep(
    bytes calldata checkData
  ) external view returns (bool upkeepNeeded, bytes memory performData) {
    if (!_isUpkeepAllowed()) return (false, '');
    return _checkUpkeep(checkData);
  }

  /// @inheritdoc IWorkflowsBase
  function pauseAutomation() external onlyOwnerOrGuardian {
    require(!_automationPaused, AutomationStateUnchanged());
    _setAutomationPaused(true);
  }

  /// @inheritdoc IWorkflowsBase
  function unpauseAutomation() external onlyOwner {
    require(_automationPaused, AutomationStateUnchanged());
    _setAutomationPaused(false);
  }

  /// @inheritdoc IWorkflowsBase
  function isAutomationPaused() public view returns (bool) {
    return _automationPaused;
  }

  /// @inheritdoc Rescuable
  function whoCanRescue() public view override returns (address) {
    return owner();
  }

  /// @inheritdoc IRescuableBase
  function maxRescue(
    address
  ) public view virtual override(IRescuableBase, RescuableBase) returns (uint256) {
    return type(uint256).max;
  }

  /// @inheritdoc IERC165
  function supportsInterface(bytes4 interfaceId) public view virtual returns (bool) {
    return
      interfaceId == type(IReceiver).interfaceId ||
      interfaceId == type(IAaveCREReceiver).interfaceId ||
      interfaceId == type(IWorkflowsBase).interfaceId ||
      interfaceId == type(IWithGuardian).interfaceId ||
      interfaceId == type(IRescuable).interfaceId ||
      interfaceId == type(IRescuableBase).interfaceId ||
      interfaceId == type(IERC165).interfaceId;
  }

  /// @dev The robot's `onReport`, only reached while the automation is not paused. `onReport` is
  /// open to anyone with any report, so each robot MUST validate it here: re-check on-chain that
  /// the action is due, or pin the forwarder and the workflow in `metadata`.
  function _onReport(bytes calldata metadata, bytes calldata report) internal virtual;

  /// @dev The robot's `checkUpkeep`, only reached while `_isUpkeepAllowed` holds.
  function _checkUpkeep(
    bytes calldata checkData
  ) internal view virtual returns (bool upkeepNeeded, bytes memory performData);

  /// @dev Gate checked before `_checkUpkeep`; extensions add conditions through `super`.
  function _isUpkeepAllowed() internal view virtual returns (bool) {
    return !_automationPaused;
  }

  function _setAutomationPaused(bool paused) internal {
    _automationPaused = paused;
    emit AutomationPaused(paused);
  }
}
