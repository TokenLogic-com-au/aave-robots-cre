// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Test} from 'forge-std/Test.sol';

import {PoolExposureExecutor} from '../src/PoolExposureExecutor.sol';
import {IPoolExposureExecutor} from '../src/IPoolExposureExecutor.sol';
import {IPoolExposureSteward} from '../src/IPoolExposureSteward.sol';

import {MockPoolExposureSteward} from './mocks/MockPoolExposureSteward.sol';
import {MockTokenizationSpoke} from './mocks/MockTokenizationSpoke.sol';

abstract contract PoolExposureExecutorBaseTest is Test {
  uint40 internal constant COOLDOWN = 1 days;
  uint256 internal constant MAX_AMOUNT = 1_000_000e6;
  uint256 internal constant AMOUNT = 250_000e6;
  uint256 internal constant START = 1_700_000_000;

  PoolExposureExecutor internal executor;
  MockPoolExposureSteward internal steward;
  MockTokenizationSpoke internal spoke;
  MockTokenizationSpoke internal otherSpoke;

  address internal router = makeAddr('router');
  address internal owner = makeAddr('owner');
  address internal guardian = makeAddr('guardian');
  address internal stranger = makeAddr('stranger');

  address internal usdc = makeAddr('usdc');
  address internal dai = makeAddr('dai');
  address internal v2Pool = makeAddr('v2Pool');
  address internal v3Pool = makeAddr('v3Pool');
  address internal otherV3Pool = makeAddr('otherV3Pool');

  function setUp() public virtual {
    vm.warp(START);

    spoke = new MockTokenizationSpoke(usdc);
    otherSpoke = new MockTokenizationSpoke(usdc);

    address predicted = vm.computeCreateAddress(address(this), vm.getNonce(address(this)) + 1);
    steward = new MockPoolExposureSteward(predicted);
    executor = new PoolExposureExecutor(
      router,
      address(steward),
      COOLDOWN,
      new address[](0),
      owner,
      guardian
    );
    assertEq(address(executor), predicted, 'executor is not the steward guardian');

    vm.prank(owner);
    executor.setMaxAmounts(_list(usdc), MAX_AMOUNT);
  }

  function _list(address underlying) internal pure returns (address[] memory list) {
    list = new address[](1);
    list[0] = underlying;
  }

  function _assertStewardCall(uint256 index, bytes memory expected) internal view {
    assertEq(steward.callAt(index), expected, 'steward calldata mismatch');
    assertEq(steward.callerAt(index), address(executor), 'steward caller mismatch');
  }
}
