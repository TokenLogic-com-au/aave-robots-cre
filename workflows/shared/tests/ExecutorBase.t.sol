// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Test} from 'forge-std/Test.sol';

import {IExecutorBase} from 'aave-cre/IExecutorBase.sol';

import {MockExecutor} from './helpers/MockExecutor.sol';

contract ExecutorBaseTest is Test {
  MockExecutor internal executor;

  address internal router = makeAddr('router');
  address internal bob = makeAddr('bob');

  function setUp() public {
    executor = new MockExecutor(router);
  }

  function test_constructor_setsState() public view {
    assertEq(executor.ROUTER(), router, 'router mismatch');
  }

  function test_constructor_revertsWith_ZeroAddress() public {
    vm.expectRevert(IExecutorBase.ZeroAddress.selector);
    new MockExecutor(address(0));
  }

  function test_execute() public {
    vm.expectEmit(true, true, true, true, address(executor));
    emit MockExecutor.Executed(hex'beef');
    vm.prank(router);
    executor.execute(hex'beef');
  }

  function test_execute_revertsWith_InvalidRouter() public {
    vm.expectRevert(IExecutorBase.InvalidRouter.selector);
    vm.prank(bob);
    executor.execute(hex'beef');
  }
}
