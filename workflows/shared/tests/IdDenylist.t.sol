// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Test, Vm} from 'forge-std/Test.sol';

import {Ownable} from 'openzeppelin-contracts/contracts/access/Ownable.sol';
import {IWithGuardian} from 'solidity-utils/contracts/access-control/interfaces/IWithGuardian.sol';

import {IWorkflowsBase} from 'aave-cre/IWorkflowsBase.sol';
import {IIdDenylist} from 'aave-cre/IIdDenylist.sol';

import {MockIdDenylistRobot} from './mocks/MockRobots.sol';

contract IdDenylistTest is Test {
  MockIdDenylistRobot internal robot;

  address internal owner = makeAddr('owner');
  address internal guardian = makeAddr('guardian');
  address internal anyone = makeAddr('anyone');

  function setUp() public {
    robot = new MockIdDenylistRobot(address(0), 0, 0, owner, guardian);
  }

  function test_fuzz_pauseId_byOwner(uint256 id) public {
    _pauseIdAs(owner, id);
  }

  function test_fuzz_pauseId_byGuardian(uint256 id) public {
    _pauseIdAs(guardian, id);
  }

  function test_fuzz_pauseId_revertsWith_OnlyGuardianOrOwnerInvalidCaller(uint256 id) public {
    vm.expectRevert(
      abi.encodeWithSelector(IWithGuardian.OnlyGuardianOrOwnerInvalidCaller.selector, anyone)
    );
    vm.prank(anyone);
    robot.pauseId(id);
  }

  function test_fuzz_pauseId_revertsWith_IdStateUnchanged(uint256 id) public {
    _pause(id);
    vm.expectRevert(abi.encodeWithSelector(IIdDenylist.IdStateUnchanged.selector, id));
    vm.prank(guardian);
    robot.pauseId(id);
  }

  function test_fuzz_unpauseId_byOwner(uint256 id) public {
    _pause(id);
    vm.expectEmit(true, true, true, true, address(robot));
    emit IIdDenylist.IdPaused(id, false);
    vm.prank(owner);
    robot.unpauseId(id);

    assertFalse(robot.isIdPaused(id), 'id should be unpaused');
  }

  function test_fuzz_unpauseId_revertsWith_OwnableUnauthorizedAccount(bool byGuardian) public {
    _pause(1);
    address caller = byGuardian ? guardian : anyone;
    vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, caller));
    vm.prank(caller);
    robot.unpauseId(1);
  }

  function test_fuzz_unpauseId_revertsWith_IdStateUnchanged(uint256 id) public {
    vm.expectRevert(abi.encodeWithSelector(IIdDenylist.IdStateUnchanged.selector, id));
    vm.prank(owner);
    robot.unpauseId(id);
  }

  function test_globalAndIdPauses_areIndependent() public {
    _pause(1);
    vm.prank(guardian);
    robot.pauseAutomation();
    vm.prank(owner);
    robot.unpauseAutomation();

    assertFalse(robot.isAutomationPaused(), 'automation should be unpaused');
    assertTrue(robot.isIdPaused(1), 'id should stay paused');
  }

  function test_checkUpkeep_skipsPausedIds() public {
    _pause(2);
    (bool needed, bytes memory performData) = robot.checkUpkeep(abi.encode(_ids(1, 2, 3)));
    assertTrue(needed, 'upkeep should be needed');
    assertEq(performData, abi.encode(_ids(1, 3)), 'paused id should be skipped');
  }

  function test_onReport_skipsPausedIds() public {
    _pause(2);
    vm.recordLogs();
    robot.onReport('', abi.encode(_ids(1, 2, 3)));

    Vm.Log[] memory logs = vm.getRecordedLogs();
    assertEq(logs.length, 2, 'only unpaused ids should execute');
    assertEq(abi.decode(logs[0].data, (uint256)), 1, 'first id mismatch');
    assertEq(abi.decode(logs[1].data, (uint256)), 3, 'second id mismatch');
  }

  function test_onReport_revertsWith_AutomationIsPaused() public {
    vm.prank(guardian);
    robot.pauseAutomation();
    vm.expectRevert(IWorkflowsBase.AutomationIsPaused.selector);
    robot.onReport('', abi.encode(_ids(1, 2, 3)));
  }

  function _pauseIdAs(address caller, uint256 id) internal {
    vm.expectEmit(true, true, true, true, address(robot));
    emit IIdDenylist.IdPaused(id, true);
    vm.prank(caller);
    robot.pauseId(id);

    assertTrue(robot.isIdPaused(id), 'id should be paused');
    assertFalse(robot.isAutomationPaused(), 'automation should stay unpaused');
  }

  function _pause(uint256 id) internal {
    vm.prank(guardian);
    robot.pauseId(id);
  }

  function _ids(uint256 a, uint256 b) internal pure returns (uint256[] memory ids) {
    ids = new uint256[](2);
    (ids[0], ids[1]) = (a, b);
  }

  function _ids(uint256 a, uint256 b, uint256 c) internal pure returns (uint256[] memory ids) {
    ids = new uint256[](3);
    (ids[0], ids[1], ids[2]) = (a, b, c);
  }
}
