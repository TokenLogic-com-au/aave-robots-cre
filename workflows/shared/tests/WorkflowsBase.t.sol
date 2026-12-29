// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Test} from 'forge-std/Test.sol';

import {Ownable} from 'openzeppelin-contracts/contracts/access/Ownable.sol';
import {IERC165} from 'openzeppelin-contracts/contracts/utils/introspection/IERC165.sol';
import {IWithGuardian} from 'solidity-utils/contracts/access-control/interfaces/IWithGuardian.sol';
import {IRescuable} from 'solidity-utils/contracts/utils/interfaces/IRescuable.sol';
import {IRescuableBase} from 'solidity-utils/contracts/utils/interfaces/IRescuableBase.sol';

import {IReceiver} from 'aave-cre/IReceiver.sol';
import {IAaveCREReceiver} from 'aave-cre/IAaveCREReceiver.sol';
import {IWorkflowsBase} from 'aave-cre/IWorkflowsBase.sol';

import {MockRobot} from './mocks/MockRobots.sol';
import {MockToken} from './mocks/MockToken.sol';

contract WorkflowsBaseTest is Test {
  MockRobot internal robot;

  address internal owner = makeAddr('owner');
  address internal guardian = makeAddr('guardian');
  address internal anyone = makeAddr('anyone');

  function setUp() public {
    robot = new MockRobot(owner, guardian);
  }

  function test_constructor_setsState() public view {
    assertEq(robot.owner(), owner, 'owner mismatch');
    assertEq(robot.guardian(), guardian, 'guardian mismatch');
    assertEq(robot.whoCanRescue(), owner, 'owner should rescue');
    assertFalse(robot.isAutomationPaused(), 'should start unpaused');
  }

  function test_supportsInterface() public view {
    assertTrue(robot.supportsInterface(type(IReceiver).interfaceId), 'IReceiver');
    assertTrue(robot.supportsInterface(type(IAaveCREReceiver).interfaceId), 'IAaveCREReceiver');
    assertTrue(robot.supportsInterface(type(IWorkflowsBase).interfaceId), 'IWorkflowsBase');
    assertTrue(robot.supportsInterface(type(IWithGuardian).interfaceId), 'IWithGuardian');
    assertTrue(robot.supportsInterface(type(IRescuable).interfaceId), 'IRescuable');
    assertTrue(robot.supportsInterface(type(IRescuableBase).interfaceId), 'IRescuableBase');
    assertTrue(robot.supportsInterface(type(IERC165).interfaceId), 'IERC165');
    assertFalse(robot.supportsInterface(0xffffffff), 'invalid interface id');
  }

  function test_onReport_forwardsToRobot() public {
    vm.expectEmit(true, true, true, true, address(robot));
    emit MockRobot.Reported(hex'aa', hex'bb');
    vm.prank(anyone);
    robot.onReport(hex'aa', hex'bb');
  }

  function test_checkUpkeep_forwardsToRobot() public view {
    (bool needed, bytes memory performData) = robot.checkUpkeep(hex'beef');
    assertTrue(needed, 'upkeep should be needed');
    assertEq(performData, hex'beef', 'performData mismatch');
  }

  function test_pauseAutomation_byOwner() public {
    _pauseAutomationAs(owner);
  }

  function test_pauseAutomation_byGuardian() public {
    _pauseAutomationAs(guardian);
  }

  function test_pauseAutomation_revertsWith_OnlyGuardianOrOwnerInvalidCaller() public {
    vm.expectRevert(
      abi.encodeWithSelector(IWithGuardian.OnlyGuardianOrOwnerInvalidCaller.selector, anyone)
    );
    vm.prank(anyone);
    robot.pauseAutomation();
  }

  function test_pauseAutomation_revertsWith_AutomationStateUnchanged() public {
    _pause();
    vm.expectRevert(IWorkflowsBase.AutomationStateUnchanged.selector);
    vm.prank(guardian);
    robot.pauseAutomation();
  }

  function test_unpauseAutomation_byOwner() public {
    _pause();
    vm.expectEmit(true, true, true, true, address(robot));
    emit IWorkflowsBase.AutomationPaused(false);
    vm.prank(owner);
    robot.unpauseAutomation();

    assertFalse(robot.isAutomationPaused(), 'should be unpaused');
  }

  function test_fuzz_unpauseAutomation_revertsWith_OwnableUnauthorizedAccount(
    bool byGuardian
  ) public {
    _pause();
    address caller = byGuardian ? guardian : anyone;
    vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, caller));
    vm.prank(caller);
    robot.unpauseAutomation();
  }

  function test_unpauseAutomation_revertsWith_AutomationStateUnchanged() public {
    vm.expectRevert(IWorkflowsBase.AutomationStateUnchanged.selector);
    vm.prank(owner);
    robot.unpauseAutomation();
  }

  function test_checkUpkeep_returnsFalse_whenPaused() public {
    _pause();
    (bool needed, bytes memory performData) = robot.checkUpkeep(hex'beef');
    assertFalse(needed, 'upkeep should not be needed');
    assertEq(performData.length, 0, 'performData should be empty');
  }

  function test_onReport_revertsWith_AutomationIsPaused() public {
    _pause();
    vm.expectRevert(IWorkflowsBase.AutomationIsPaused.selector);
    robot.onReport('', hex'bb');
  }

  function test_emergencyTokenTransfer_byOwner() public {
    MockToken token = new MockToken();
    token.mint(address(robot), 100);

    vm.expectEmit(true, true, true, true, address(robot));
    emit IRescuableBase.ERC20Rescued(owner, address(token), anyone, 100);
    vm.prank(owner);
    robot.emergencyTokenTransfer(address(token), anyone, 100);
    assertEq(token.balanceOf(anyone), 100, 'tokens not rescued');
  }

  function test_emergencyEtherTransfer_byOwner() public {
    vm.deal(address(robot), 1 ether);

    vm.expectEmit(true, true, true, true, address(robot));
    emit IRescuableBase.NativeTokensRescued(owner, anyone, 1 ether);
    vm.prank(owner);
    robot.emergencyEtherTransfer(anyone, 1 ether);
    assertEq(anyone.balance, 1 ether, 'native not rescued');
  }

  function test_fuzz_maxRescue_isUnlimited(address token) public view {
    assertEq(robot.maxRescue(token), type(uint256).max, 'every token should be rescuable');
  }

  function test_fuzz_emergencyTokenTransfer_revertsWith_OnlyRescueGuardian(bool byGuardian) public {
    vm.expectRevert(IRescuable.OnlyRescueGuardian.selector);
    vm.prank(byGuardian ? guardian : anyone);
    robot.emergencyTokenTransfer(address(1), anyone, 1);
  }

  function test_fuzz_emergencyEtherTransfer_revertsWith_OnlyRescueGuardian(bool byGuardian) public {
    vm.expectRevert(IRescuable.OnlyRescueGuardian.selector);
    vm.prank(byGuardian ? guardian : anyone);
    robot.emergencyEtherTransfer(anyone, 1);
  }

  function _pauseAutomationAs(address caller) internal {
    vm.expectEmit(true, true, true, true, address(robot));
    emit IWorkflowsBase.AutomationPaused(true);
    vm.prank(caller);
    robot.pauseAutomation();

    assertTrue(robot.isAutomationPaused(), 'should be paused');
  }

  function _pause() internal {
    vm.prank(guardian);
    robot.pauseAutomation();
  }
}
