// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Test} from 'forge-std/Test.sol';

import {IWithGuardian} from 'solidity-utils/contracts/access-control/interfaces/IWithGuardian.sol';
import {AggregatorInterface} from 'aave-v3-origin/contracts/dependencies/chainlink/AggregatorInterface.sol';

import {IERC165} from 'openzeppelin-contracts/contracts/utils/introspection/IERC165.sol';

import {IWorkflowsBase} from 'aave-cre/IWorkflowsBase.sol';
import {IGasCappedWorkflowsBase} from 'aave-cre/IGasCappedWorkflowsBase.sol';

import {MockGasCappedRobot} from './mocks/MockRobots.sol';

contract GasCappedWorkflowsBaseTest is Test {
  uint256 internal constant MAX_GAS_PRICE = 150 gwei;
  uint256 internal constant MAX_AGE = 2 hours;

  MockGasCappedRobot internal robot;

  address internal owner = makeAddr('owner');
  address internal guardian = makeAddr('guardian');
  address internal anyone = makeAddr('anyone');
  address internal oracle = makeAddr('gas-price-oracle');

  function setUp() public {
    vm.warp(30 days);
    _mockGasPrice(10 gwei);
    robot = new MockGasCappedRobot(oracle, MAX_GAS_PRICE, MAX_AGE, owner, guardian);
  }

  function test_constructor_setsState() public view {
    assertEq(robot.GAS_PRICE_ORACLE(), oracle, 'oracle mismatch');
    assertEq(robot.getMaxGasPrice(), MAX_GAS_PRICE, 'max gas price mismatch');
    assertEq(robot.GAS_PRICE_MAX_AGE(), MAX_AGE, 'max age mismatch');
  }

  function test_supportsInterface() public view {
    assertTrue(
      robot.supportsInterface(type(IGasCappedWorkflowsBase).interfaceId),
      'IGasCappedWorkflowsBase'
    );
    assertTrue(robot.supportsInterface(type(IWorkflowsBase).interfaceId), 'IWorkflowsBase');
    assertTrue(robot.supportsInterface(type(IERC165).interfaceId), 'IERC165');
    assertFalse(robot.supportsInterface(0xffffffff), 'invalid interface id');
  }

  function test_constructor_emitsEvents() public {
    address deployed = vm.computeCreateAddress(address(this), vm.getNonce(address(this)));
    vm.expectEmit(true, true, true, true, deployed);
    emit IGasCappedWorkflowsBase.GasPriceOracleSet(oracle, MAX_AGE);
    vm.expectEmit(true, true, true, true, deployed);
    emit IGasCappedWorkflowsBase.MaxGasPriceSet(MAX_GAS_PRICE);
    new MockGasCappedRobot(oracle, MAX_GAS_PRICE, MAX_AGE, owner, guardian);
  }

  function test_constructor_withoutOracle_emitsEvents() public {
    address deployed = vm.computeCreateAddress(address(this), vm.getNonce(address(this)));
    vm.expectEmit(true, true, true, true, deployed);
    emit IGasCappedWorkflowsBase.GasPriceOracleSet(address(0), 0);
    vm.expectEmit(true, true, true, true, deployed);
    emit IGasCappedWorkflowsBase.MaxGasPriceSet(0);
    new MockGasCappedRobot(address(0), 0, 0, owner, guardian);
  }

  function test_constructor_withoutOracle_isUncapped() public {
    robot = new MockGasCappedRobot(address(0), 0, 0, owner, guardian);
    assertEq(robot.GAS_PRICE_ORACLE(), address(0), 'oracle should be unset');
    assertEq(robot.getMaxGasPrice(), 0, 'max gas price should be unset');
    assertEq(robot.GAS_PRICE_MAX_AGE(), 0, 'max age should be unset');
    assertTrue(robot.isGasPriceInRange(), 'uncapped should always be in range');
  }

  function test_constructor_revertsWith_InvalidMaxGasPrice() public {
    vm.expectRevert(IGasCappedWorkflowsBase.InvalidMaxGasPrice.selector);
    new MockGasCappedRobot(oracle, 0, MAX_AGE, owner, guardian);
  }

  function test_constructor_revertsWith_InvalidGasPriceMaxAge() public {
    vm.expectRevert(IGasCappedWorkflowsBase.InvalidGasPriceMaxAge.selector);
    new MockGasCappedRobot(oracle, MAX_GAS_PRICE, 0, owner, guardian);
  }

  function test_constructor_revertsWith_GasPriceCapNotSupported() public {
    vm.expectRevert(IGasCappedWorkflowsBase.GasPriceCapNotSupported.selector);
    new MockGasCappedRobot(address(0), MAX_GAS_PRICE, 0, owner, guardian);
  }

  function test_constructor_withoutOracle_revertsWith_GasPriceCapNotSupported_onMaxAge() public {
    vm.expectRevert(IGasCappedWorkflowsBase.GasPriceCapNotSupported.selector);
    new MockGasCappedRobot(address(0), 0, MAX_AGE, owner, guardian);
  }

  function test_fuzz_setMaxGasPrice_byOwner(uint256 maxGasPrice) public {
    _setMaxGasPriceAs(owner, maxGasPrice);
  }

  function test_fuzz_setMaxGasPrice_byGuardian(uint256 maxGasPrice) public {
    _setMaxGasPriceAs(guardian, maxGasPrice);
  }

  function test_setMaxGasPrice_revertsWith_OnlyGuardianOrOwnerInvalidCaller() public {
    vm.expectRevert(
      abi.encodeWithSelector(IWithGuardian.OnlyGuardianOrOwnerInvalidCaller.selector, anyone)
    );
    vm.prank(anyone);
    robot.setMaxGasPrice(1);
  }

  function test_setMaxGasPrice_revertsWith_InvalidMaxGasPrice() public {
    vm.expectRevert(IGasCappedWorkflowsBase.InvalidMaxGasPrice.selector);
    vm.prank(owner);
    robot.setMaxGasPrice(0);
  }

  function test_setMaxGasPrice_revertsWith_MaxGasPriceUnchanged() public {
    vm.expectRevert(IGasCappedWorkflowsBase.MaxGasPriceUnchanged.selector);
    vm.prank(owner);
    robot.setMaxGasPrice(MAX_GAS_PRICE);
  }

  function test_setMaxGasPrice_revertsWith_GasPriceCapNotSupported() public {
    robot = new MockGasCappedRobot(address(0), 0, 0, owner, guardian);
    vm.expectRevert(IGasCappedWorkflowsBase.GasPriceCapNotSupported.selector);
    vm.prank(owner);
    robot.setMaxGasPrice(1);
  }

  function test_fuzz_isGasPriceInRange(int256 answer, uint256 age) public {
    age = bound(age, 0, block.timestamp);
    _mockGasPrice(answer, block.timestamp - age);
    assertEq(
      robot.isGasPriceInRange(),
      age > MAX_AGE || (answer >= 0 && uint256(answer) <= MAX_GAS_PRICE),
      'range mismatch'
    );
  }

  function test_isGasPriceInRange_ignoresStaleAnswer() public {
    _mockGasPrice(int256(MAX_GAS_PRICE + 1), block.timestamp - MAX_AGE);
    assertFalse(robot.isGasPriceInRange(), 'answer at max age should be used');

    _mockGasPrice(int256(MAX_GAS_PRICE + 1), block.timestamp - MAX_AGE - 1);
    assertTrue(robot.isGasPriceInRange(), 'answer past max age should be ignored');
  }

  function test_fuzz_isGasPriceInRange_usesAnswerAheadOfBlock(uint256 ahead) public {
    ahead = bound(ahead, 1, 365 days);
    _mockGasPrice(int256(MAX_GAS_PRICE + 1), block.timestamp + ahead);
    assertFalse(robot.isGasPriceInRange(), 'answer ahead of the block should be used');
  }

  function test_fuzz_checkUpkeep_respectsGasPriceCap(uint256 gasPrice) public {
    gasPrice = bound(gasPrice, 0, 2 * MAX_GAS_PRICE);
    _mockGasPrice(int256(gasPrice));
    (bool needed, ) = robot.checkUpkeep('');
    assertEq(needed, gasPrice <= MAX_GAS_PRICE, 'upkeep should follow the cap');
  }

  function test_checkUpkeep_ignoresCap_whenAnswerIsStale() public {
    _mockGasPrice(int256(MAX_GAS_PRICE + 1), block.timestamp - MAX_AGE - 1);
    (bool needed, ) = robot.checkUpkeep('');
    assertTrue(needed, 'stale answer should not cap the robot');
  }

  function test_checkUpkeep_returnsFalse_whenPaused_withoutReadingOracle() public {
    vm.prank(guardian);
    robot.pauseAutomation();
    vm.mockCallRevert(
      oracle,
      abi.encodeWithSelector(AggregatorInterface.latestRoundData.selector),
      ''
    );

    (bool needed, ) = robot.checkUpkeep('');
    assertFalse(needed, 'upkeep should not be needed');
  }

  function test_onReport_ignoresGasPriceCap() public {
    _mockGasPrice(int256(MAX_GAS_PRICE + 1));
    vm.expectEmit(true, true, true, true, address(robot));
    emit MockGasCappedRobot.Reported(hex'01');
    robot.onReport('', hex'01');
  }

  function test_onReport_revertsWith_AutomationIsPaused() public {
    vm.prank(guardian);
    robot.pauseAutomation();
    vm.expectRevert(IWorkflowsBase.AutomationIsPaused.selector);
    robot.onReport('', hex'01');
  }

  function _setMaxGasPriceAs(address caller, uint256 maxGasPrice) internal {
    maxGasPrice = bound(maxGasPrice, 1, type(uint256).max);
    vm.assume(maxGasPrice != MAX_GAS_PRICE);
    vm.expectEmit(true, true, true, true, address(robot));
    emit IGasCappedWorkflowsBase.MaxGasPriceSet(maxGasPrice);
    vm.prank(caller);
    robot.setMaxGasPrice(maxGasPrice);

    assertEq(robot.getMaxGasPrice(), maxGasPrice, 'max gas price not updated');
  }

  function _mockGasPrice(int256 answer) internal {
    _mockGasPrice(answer, block.timestamp);
  }

  function _mockGasPrice(int256 answer, uint256 updatedAt) internal {
    vm.mockCall(
      oracle,
      abi.encodeWithSelector(AggregatorInterface.latestRoundData.selector),
      abi.encode(uint80(1), answer, updatedAt, updatedAt, uint80(1))
    );
  }
}
