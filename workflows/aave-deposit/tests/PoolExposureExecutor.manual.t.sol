// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {IWithGuardian} from 'solidity-utils/contracts/access-control/interfaces/IWithGuardian.sol';

import {IExecutorBase} from 'aave-cre/IExecutorBase.sol';

import {IPoolExposureExecutor} from '../src/IPoolExposureExecutor.sol';
import {IPoolExposureSteward} from '../src/IPoolExposureSteward.sol';

import {PoolExposureExecutorBaseTest} from './PoolExposureExecutorBase.t.sol';

contract PoolExposureExecutorManualTest is PoolExposureExecutorBaseTest {
  uint256 internal constant RESULT = 123e6;

  /// @dev Above the automation maximum: manual actions are not limited.
  uint256 internal constant MANUAL_AMOUNT = MAX_AMOUNT * 10;

  function setUp() public override {
    super.setUp();
    steward.setResult(RESULT);
  }

  function test_depositV3() public {
    vm.prank(guardian);
    executor.depositV3(v3Pool, usdc, MANUAL_AMOUNT);

    _assertOnlyCall(abi.encodeCall(IPoolExposureSteward.depositV3, (v3Pool, usdc, MANUAL_AMOUNT)));
  }

  function test_depositV4() public {
    vm.prank(guardian);
    uint256 shares = executor.depositV4(address(spoke), MANUAL_AMOUNT);

    assertEq(shares, RESULT, 'result mismatch');
    _assertOnlyCall(
      abi.encodeCall(IPoolExposureSteward.depositV4, (address(spoke), MANUAL_AMOUNT))
    );
  }

  function test_withdrawV2() public {
    vm.prank(guardian);
    executor.withdrawV2(v2Pool, usdc, MANUAL_AMOUNT);

    _assertOnlyCall(abi.encodeCall(IPoolExposureSteward.withdrawV2, (v2Pool, usdc, MANUAL_AMOUNT)));
  }

  function test_withdrawV3() public {
    vm.prank(guardian);
    executor.withdrawV3(v3Pool, usdc, MANUAL_AMOUNT);

    _assertOnlyCall(abi.encodeCall(IPoolExposureSteward.withdrawV3, (v3Pool, usdc, MANUAL_AMOUNT)));
  }

  function test_withdrawV4() public {
    vm.prank(guardian);
    uint256 withdrawn = executor.withdrawV4(address(spoke), MANUAL_AMOUNT);

    assertEq(withdrawn, RESULT, 'result mismatch');
    _assertOnlyCall(
      abi.encodeCall(IPoolExposureSteward.withdrawV4, (address(spoke), MANUAL_AMOUNT))
    );
  }

  function test_migrateV2toV3() public {
    vm.prank(guardian);
    executor.migrateV2toV3(v2Pool, v3Pool, usdc, MANUAL_AMOUNT);

    _assertOnlyCall(
      abi.encodeCall(IPoolExposureSteward.migrateV2toV3, (v2Pool, v3Pool, usdc, MANUAL_AMOUNT))
    );
  }

  function test_migrateBetweenV3() public {
    vm.prank(guardian);
    executor.migrateBetweenV3(v3Pool, otherV3Pool, usdc, MANUAL_AMOUNT);

    _assertOnlyCall(
      abi.encodeCall(
        IPoolExposureSteward.migrateBetweenV3,
        (v3Pool, otherV3Pool, usdc, MANUAL_AMOUNT)
      )
    );
  }

  function test_migrateV2toV4() public {
    vm.prank(guardian);
    uint256 shares = executor.migrateV2toV4(v2Pool, address(spoke), MANUAL_AMOUNT);

    assertEq(shares, RESULT, 'result mismatch');
    _assertOnlyCall(
      abi.encodeCall(IPoolExposureSteward.migrateV2toV4, (v2Pool, address(spoke), MANUAL_AMOUNT))
    );
  }

  function test_migrateV3toV4() public {
    vm.prank(guardian);
    uint256 shares = executor.migrateV3toV4(v3Pool, address(spoke), MANUAL_AMOUNT);

    assertEq(shares, RESULT, 'result mismatch');
    _assertOnlyCall(
      abi.encodeCall(IPoolExposureSteward.migrateV3toV4, (v3Pool, address(spoke), MANUAL_AMOUNT))
    );
  }

  function test_migrateBetweenV4() public {
    vm.prank(guardian);
    uint256 shares = executor.migrateBetweenV4(address(spoke), address(otherSpoke), MANUAL_AMOUNT);

    assertEq(shares, RESULT, 'result mismatch');
    _assertOnlyCall(
      abi.encodeCall(
        IPoolExposureSteward.migrateBetweenV4,
        (address(spoke), address(otherSpoke), MANUAL_AMOUNT)
      )
    );
  }

  function test_updateStewardGuardian() public {
    address newGuardian = makeAddr('newGuardian');

    vm.prank(guardian);
    executor.updateStewardGuardian(newGuardian);

    assertEq(steward.guardian(), newGuardian, 'steward guardian mismatch');
    _assertOnlyCall(abi.encodeCall(IPoolExposureSteward.updateGuardian, (newGuardian)));
  }

  function test_updateStewardGuardian_revertsWith_ZeroAddress() public {
    vm.expectRevert(IExecutorBase.ZeroAddress.selector);
    vm.prank(guardian);
    executor.updateStewardGuardian(address(0));
  }

  /// @dev The owner has the same manual access as the guardian.
  function test_manualActions_asOwner() public {
    vm.startPrank(owner);
    executor.depositV3(v3Pool, usdc, MANUAL_AMOUNT);
    executor.withdrawV3(v3Pool, usdc, MANUAL_AMOUNT);
    vm.stopPrank();

    assertEq(steward.callCount(), 2, 'steward call count mismatch');
  }

  /// @dev Manual actions ignore the pause, the maximum amount and the cooldown of the automation.
  function test_manualActions_ignoreAutomationLimits() public {
    vm.prank(router);
    executor.execute(_automatedDeposit());

    vm.startPrank(guardian);
    executor.pauseAutomation();
    executor.depositV3(v3Pool, usdc, MANUAL_AMOUNT);
    executor.depositV3(v3Pool, dai, MANUAL_AMOUNT);
    vm.stopPrank();

    assertEq(steward.callCount(), 3, 'steward call count mismatch');
    assertEq(executor.getLastAutomatedCall(dai), 0, 'manual action started a cooldown');
  }

  /// @dev Neither a stranger nor the router can use the manual entry point.
  function test_manualActions_revertWith_OnlyGuardianOrOwnerInvalidCaller() public {
    address[2] memory callers = [stranger, router];
    address spokeAddress = address(spoke);
    address otherSpokeAddress = address(otherSpoke);

    for (uint256 i = 0; i < callers.length; i++) {
      address caller = callers[i];
      bytes memory err = abi.encodeWithSelector(
        IWithGuardian.OnlyGuardianOrOwnerInvalidCaller.selector,
        caller
      );
      vm.startPrank(caller);

      vm.expectRevert(err);
      executor.depositV3(v3Pool, usdc, AMOUNT);
      vm.expectRevert(err);
      executor.depositV4(spokeAddress, AMOUNT);
      vm.expectRevert(err);
      executor.withdrawV2(v2Pool, usdc, AMOUNT);
      vm.expectRevert(err);
      executor.withdrawV3(v3Pool, usdc, AMOUNT);
      vm.expectRevert(err);
      executor.withdrawV4(spokeAddress, AMOUNT);
      vm.expectRevert(err);
      executor.migrateV2toV3(v2Pool, v3Pool, usdc, AMOUNT);
      vm.expectRevert(err);
      executor.migrateBetweenV3(v3Pool, otherV3Pool, usdc, AMOUNT);
      vm.expectRevert(err);
      executor.migrateV2toV4(v2Pool, spokeAddress, AMOUNT);
      vm.expectRevert(err);
      executor.migrateV3toV4(v3Pool, spokeAddress, AMOUNT);
      vm.expectRevert(err);
      executor.migrateBetweenV4(spokeAddress, otherSpokeAddress, AMOUNT);
      vm.expectRevert(err);
      executor.updateStewardGuardian(caller);

      vm.stopPrank();
    }

    assertEq(steward.callCount(), 0, 'steward was called');
  }

  function _assertOnlyCall(bytes memory expected) internal view {
    assertEq(steward.callCount(), 1, 'steward call count mismatch');
    _assertStewardCall(0, expected);
  }

  function _automatedDeposit() internal view returns (bytes memory) {
    IPoolExposureExecutor.AutomatedCall[] memory calls = new IPoolExposureExecutor.AutomatedCall[](
      1
    );
    calls[0] = IPoolExposureExecutor.AutomatedCall({
      action: IPoolExposureExecutor.Action.DepositV3,
      source: address(0),
      destination: v3Pool,
      underlying: usdc,
      amount: AMOUNT
    });
    return abi.encode(calls);
  }
}
