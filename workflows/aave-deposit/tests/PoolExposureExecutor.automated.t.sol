// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Ownable} from 'openzeppelin-contracts/contracts/access/Ownable.sol';
import {IWithGuardian} from 'solidity-utils/contracts/access-control/interfaces/IWithGuardian.sol';

import {IExecutorBase} from 'aave-cre/IExecutorBase.sol';

import {PoolExposureExecutor} from '../src/PoolExposureExecutor.sol';
import {IPoolExposureExecutor} from '../src/IPoolExposureExecutor.sol';
import {IPoolExposureSteward} from '../src/IPoolExposureSteward.sol';

import {PoolExposureExecutorBaseTest} from './PoolExposureExecutorBase.t.sol';

contract PoolExposureExecutorAutomatedTest is PoolExposureExecutorBaseTest {
  function test_constructor() public view {
    assertEq(executor.ROUTER(), router, 'router mismatch');
    assertEq(address(executor.STEWARD()), address(steward), 'steward mismatch');
    assertEq(executor.getCooldown(), COOLDOWN, 'cooldown mismatch');
    assertEq(executor.owner(), owner, 'owner mismatch');
    assertEq(executor.guardian(), guardian, 'guardian mismatch');
    assertFalse(executor.isAutomationPaused(), 'automation starts paused');
  }

  function test_constructor_revertsWith_ZeroAddress_whenRouterIsZero() public {
    vm.expectRevert(IExecutorBase.ZeroAddress.selector);
    new PoolExposureExecutor(
      address(0),
      address(steward),
      COOLDOWN,
      new address[](0),
      owner,
      guardian
    );
  }

  function test_constructor_revertsWith_ZeroAddress_whenStewardIsZero() public {
    vm.expectRevert(IExecutorBase.ZeroAddress.selector);
    new PoolExposureExecutor(router, address(0), COOLDOWN, new address[](0), owner, guardian);
  }

  function test_constructor_revertsWith_ZeroAddress_whenGuardianIsZero() public {
    vm.expectRevert(IExecutorBase.ZeroAddress.selector);
    new PoolExposureExecutor(
      router,
      address(steward),
      COOLDOWN,
      new address[](0),
      owner,
      address(0)
    );
  }

  function test_constructor_revertsWith_OwnableInvalidOwner() public {
    vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableInvalidOwner.selector, address(0)));
    new PoolExposureExecutor(
      router,
      address(steward),
      COOLDOWN,
      new address[](0),
      address(0),
      guardian
    );
  }

  function test_execute_revertsWith_InvalidRouter() public {
    bytes memory payload = _payload(_depositV3(usdc, AMOUNT));

    vm.expectRevert(IExecutorBase.InvalidRouter.selector);
    vm.prank(guardian);
    executor.execute(payload);
  }

  function test_execute_revertsWith_AutomationIsPaused() public {
    vm.prank(guardian);
    executor.pauseAutomation();

    vm.expectRevert(IPoolExposureExecutor.AutomationIsPaused.selector);
    _execute(_payload(_depositV3(usdc, AMOUNT)));
  }

  function test_execute_revertsWith_NothingToExecute() public {
    vm.expectRevert(IPoolExposureExecutor.NothingToExecute.selector);
    _execute(abi.encode(new IPoolExposureExecutor.AutomatedCall[](0)));
  }

  function test_execute_depositV3() public {
    IPoolExposureExecutor.AutomatedCall memory call = _depositV3(usdc, AMOUNT);

    vm.expectEmit(true, true, true, true, address(executor));
    emit IPoolExposureExecutor.AutomatedCallExecuted(
      IPoolExposureExecutor.Action.DepositV3,
      usdc,
      address(0),
      v3Pool,
      AMOUNT
    );
    _execute(_payload(call));

    assertEq(steward.callCount(), 1, 'steward call count mismatch');
    _assertStewardCall(0, abi.encodeCall(IPoolExposureSteward.depositV3, (v3Pool, usdc, AMOUNT)));
    assertEq(executor.getLastAutomatedCall(usdc), START, 'last automated call mismatch');
  }

  function test_execute_depositV4() public {
    _execute(_payload(_call(IPoolExposureExecutor.Action.DepositV4, address(0), address(spoke))));

    assertEq(steward.callCount(), 1, 'steward call count mismatch');
    _assertStewardCall(0, abi.encodeCall(IPoolExposureSteward.depositV4, (address(spoke), AMOUNT)));
    assertEq(executor.getLastAutomatedCall(usdc), START, 'last automated call mismatch');
  }

  function test_execute_migrateV2ToV3() public {
    _execute(_payload(_call(IPoolExposureExecutor.Action.MigrateV2ToV3, v2Pool, v3Pool)));

    assertEq(steward.callCount(), 1, 'steward call count mismatch');
    _assertStewardCall(
      0,
      abi.encodeCall(IPoolExposureSteward.migrateV2toV3, (v2Pool, v3Pool, usdc, AMOUNT))
    );
  }

  function test_execute_migrateV2ToV4() public {
    _execute(_payload(_call(IPoolExposureExecutor.Action.MigrateV2ToV4, v2Pool, address(spoke))));

    assertEq(steward.callCount(), 1, 'steward call count mismatch');
    _assertStewardCall(
      0,
      abi.encodeCall(IPoolExposureSteward.migrateV2toV4, (v2Pool, address(spoke), AMOUNT))
    );
  }

  function test_execute_migrateV3ToV4() public {
    _execute(_payload(_call(IPoolExposureExecutor.Action.MigrateV3ToV4, v3Pool, address(spoke))));

    assertEq(steward.callCount(), 1, 'steward call count mismatch');
    _assertStewardCall(
      0,
      abi.encodeCall(IPoolExposureSteward.migrateV3toV4, (v3Pool, address(spoke), AMOUNT))
    );
  }

  /// @dev A V4 action is limited by the underlying of its TokenizationSpoke, whatever the payload says.
  function test_execute_v4UsesTheUnderlyingOfTheSpoke() public {
    IPoolExposureExecutor.AutomatedCall memory call = _call(
      IPoolExposureExecutor.Action.DepositV4,
      address(0),
      address(spoke)
    );
    call.underlying = dai;

    vm.expectEmit(true, true, true, true, address(executor));
    emit IPoolExposureExecutor.AutomatedCallExecuted(
      IPoolExposureExecutor.Action.DepositV4,
      usdc,
      address(0),
      address(spoke),
      AMOUNT
    );
    _execute(_payload(call));

    assertEq(executor.getLastAutomatedCall(usdc), START, 'usdc cooldown not started');
    assertEq(executor.getLastAutomatedCall(dai), 0, 'dai cooldown started');
  }

  function test_execute_severalUnderlyings() public {
    vm.prank(owner);
    executor.setMaxAmounts(_list(dai), MAX_AMOUNT);

    IPoolExposureExecutor.AutomatedCall[] memory calls = new IPoolExposureExecutor.AutomatedCall[](
      2
    );
    calls[0] = _depositV3(usdc, AMOUNT);
    calls[1] = _depositV3(dai, AMOUNT);
    _execute(abi.encode(calls));

    assertEq(steward.callCount(), 2, 'steward call count mismatch');
    _assertStewardCall(0, abi.encodeCall(IPoolExposureSteward.depositV3, (v3Pool, usdc, AMOUNT)));
    _assertStewardCall(1, abi.encodeCall(IPoolExposureSteward.depositV3, (v3Pool, dai, AMOUNT)));
  }

  function test_execute_atMaxAmount() public {
    _execute(_payload(_depositV3(usdc, MAX_AMOUNT)));

    assertEq(steward.callCount(), 1, 'steward call count mismatch');
  }

  function test_execute_revertsWith_InvalidAmount_whenAboveMax() public {
    vm.expectRevert(
      abi.encodeWithSelector(
        IPoolExposureExecutor.InvalidAmount.selector,
        usdc,
        MAX_AMOUNT + 1,
        MAX_AMOUNT
      )
    );
    _execute(_payload(_depositV3(usdc, MAX_AMOUNT + 1)));
  }

  function test_execute_revertsWith_InvalidAmount_whenZero() public {
    vm.expectRevert(
      abi.encodeWithSelector(IPoolExposureExecutor.InvalidAmount.selector, usdc, 0, MAX_AMOUNT)
    );
    _execute(_payload(_depositV3(usdc, 0)));
  }

  function test_execute_revertsWith_InvalidAmount_whenUnderlyingHasNoMax() public {
    vm.expectRevert(
      abi.encodeWithSelector(IPoolExposureExecutor.InvalidAmount.selector, dai, AMOUNT, 0)
    );
    _execute(_payload(_depositV3(dai, AMOUNT)));
  }

  function test_execute_revertsWith_CooldownNotElapsed() public {
    _execute(_payload(_depositV3(usdc, AMOUNT)));

    vm.warp(START + COOLDOWN - 1);
    vm.expectRevert(
      abi.encodeWithSelector(
        IPoolExposureExecutor.CooldownNotElapsed.selector,
        usdc,
        START + COOLDOWN
      )
    );
    _execute(_payload(_depositV3(usdc, AMOUNT)));
  }

  /// @dev The cooldown is per underlying: a second action on it reverts the whole report.
  function test_execute_revertsWith_CooldownNotElapsed_whenSameUnderlyingTwiceInAReport() public {
    IPoolExposureExecutor.AutomatedCall[] memory calls = new IPoolExposureExecutor.AutomatedCall[](
      2
    );
    calls[0] = _depositV3(usdc, AMOUNT);
    calls[1] = _call(IPoolExposureExecutor.Action.DepositV4, address(0), address(spoke));

    vm.expectRevert(
      abi.encodeWithSelector(
        IPoolExposureExecutor.CooldownNotElapsed.selector,
        usdc,
        START + COOLDOWN
      )
    );
    _execute(abi.encode(calls));

    assertEq(steward.callCount(), 0, 'steward was called');
  }

  function test_execute_afterCooldown() public {
    _execute(_payload(_depositV3(usdc, AMOUNT)));

    vm.warp(START + COOLDOWN);
    _execute(_payload(_depositV3(usdc, AMOUNT)));

    assertEq(steward.callCount(), 2, 'steward call count mismatch');
    assertEq(executor.getLastAutomatedCall(usdc), START + COOLDOWN, 'last automated call mismatch');
  }

  /// @dev A report whose steward call fails leaves the cooldown untouched, so it can be retried.
  function test_execute_revertsWhenTheStewardReverts() public {
    steward.setReverts(true);

    vm.expectRevert('steward reverted');
    _execute(_payload(_depositV3(usdc, AMOUNT)));

    assertEq(executor.getLastAutomatedCall(usdc), 0, 'cooldown started');
  }

  function test_fuzz_execute_amount(uint256 amount) public {
    amount = bound(amount, 1, MAX_AMOUNT);

    _execute(_payload(_depositV3(usdc, amount)));

    _assertStewardCall(0, abi.encodeCall(IPoolExposureSteward.depositV3, (v3Pool, usdc, amount)));
  }

  function test_constructor_setsNoMaximumOnTheUnderlyings() public {
    address[] memory underlyings = new address[](2);
    underlyings[0] = usdc;
    underlyings[1] = dai;

    vm.expectEmit(true, true, true, true);
    emit IPoolExposureExecutor.MaxAmountSet(usdc, type(uint256).max);
    vm.expectEmit(true, true, true, true);
    emit IPoolExposureExecutor.MaxAmountSet(dai, type(uint256).max);
    PoolExposureExecutor other = new PoolExposureExecutor(
      router,
      address(steward),
      COOLDOWN,
      underlyings,
      owner,
      guardian
    );

    assertEq(other.getMaxAmount(usdc), type(uint256).max, 'usdc max amount mismatch');
    assertEq(other.getMaxAmount(dai), type(uint256).max, 'dai max amount mismatch');
  }

  /// @dev With no maximum, the automation can ask the steward for the full balance.
  function test_execute_withNoMaximum() public {
    vm.prank(owner);
    executor.setMaxAmounts(_list(usdc), type(uint256).max);

    _execute(_payload(_depositV3(usdc, type(uint256).max)));

    _assertStewardCall(
      0,
      abi.encodeCall(IPoolExposureSteward.depositV3, (v3Pool, usdc, type(uint256).max))
    );
  }

  function test_setMaxAmounts() public {
    address[] memory underlyings = new address[](2);
    underlyings[0] = usdc;
    underlyings[1] = dai;

    vm.expectEmit(true, true, true, true, address(executor));
    emit IPoolExposureExecutor.MaxAmountSet(usdc, 5e18);
    vm.expectEmit(true, true, true, true, address(executor));
    emit IPoolExposureExecutor.MaxAmountSet(dai, 5e18);
    vm.prank(owner);
    executor.setMaxAmounts(underlyings, 5e18);

    assertEq(executor.getMaxAmount(usdc), 5e18, 'usdc max amount mismatch');
    assertEq(executor.getMaxAmount(dai), 5e18, 'dai max amount mismatch');
  }

  /// @dev Zero takes the underlying away from the automation.
  function test_setMaxAmounts_zeroRemovesTheUnderlying() public {
    vm.prank(owner);
    executor.setMaxAmounts(_list(usdc), 0);

    vm.expectRevert(
      abi.encodeWithSelector(IPoolExposureExecutor.InvalidAmount.selector, usdc, AMOUNT, 0)
    );
    _execute(_payload(_depositV3(usdc, AMOUNT)));
  }

  function test_setMaxAmounts_revertsWith_OwnableUnauthorizedAccount() public {
    vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, guardian));
    vm.prank(guardian);
    executor.setMaxAmounts(_list(dai), 5e18);
  }

  function test_setMaxAmounts_revertsWith_ZeroAddress() public {
    vm.expectRevert(IExecutorBase.ZeroAddress.selector);
    vm.prank(owner);
    executor.setMaxAmounts(_list(address(0)), 5e18);
  }

  function test_setCooldown() public {
    vm.expectEmit(true, true, true, true, address(executor));
    emit IPoolExposureExecutor.CooldownSet(7 days);
    vm.prank(owner);
    executor.setCooldown(7 days);

    assertEq(executor.getCooldown(), 7 days, 'cooldown mismatch');
  }

  function test_setCooldown_revertsWith_OwnableUnauthorizedAccount() public {
    vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, guardian));
    vm.prank(guardian);
    executor.setCooldown(7 days);
  }

  function test_pauseAutomation() public {
    vm.expectEmit(true, true, true, true, address(executor));
    emit IPoolExposureExecutor.AutomationPaused(true);
    vm.prank(guardian);
    executor.pauseAutomation();

    assertTrue(executor.isAutomationPaused(), 'automation not paused');
  }

  function test_pauseAutomation_revertsWith_OnlyGuardianOrOwnerInvalidCaller() public {
    vm.expectRevert(
      abi.encodeWithSelector(IWithGuardian.OnlyGuardianOrOwnerInvalidCaller.selector, stranger)
    );
    vm.prank(stranger);
    executor.pauseAutomation();
  }

  function test_pauseAutomation_revertsWith_StateUnchanged() public {
    vm.prank(owner);
    executor.pauseAutomation();

    vm.expectRevert(IPoolExposureExecutor.StateUnchanged.selector);
    vm.prank(guardian);
    executor.pauseAutomation();
  }

  /// @dev The guardian can resume the automation it paused, without the owner.
  function test_unpauseAutomation() public {
    vm.startPrank(guardian);
    executor.pauseAutomation();

    vm.expectEmit(true, true, true, true, address(executor));
    emit IPoolExposureExecutor.AutomationPaused(false);
    executor.unpauseAutomation();
    vm.stopPrank();

    assertFalse(executor.isAutomationPaused(), 'automation still paused');

    _execute(_payload(_depositV3(usdc, AMOUNT)));
    assertEq(steward.callCount(), 1, 'steward call count mismatch');
  }

  function test_unpauseAutomation_revertsWith_OnlyGuardianOrOwnerInvalidCaller() public {
    vm.prank(guardian);
    executor.pauseAutomation();

    vm.expectRevert(
      abi.encodeWithSelector(IWithGuardian.OnlyGuardianOrOwnerInvalidCaller.selector, stranger)
    );
    vm.prank(stranger);
    executor.unpauseAutomation();
  }

  function test_unpauseAutomation_revertsWith_StateUnchanged() public {
    vm.expectRevert(IPoolExposureExecutor.StateUnchanged.selector);
    vm.prank(owner);
    executor.unpauseAutomation();
  }

  function _execute(bytes memory payload) internal {
    vm.prank(router);
    executor.execute(payload);
  }

  function _payload(
    IPoolExposureExecutor.AutomatedCall memory call
  ) internal pure returns (bytes memory) {
    IPoolExposureExecutor.AutomatedCall[] memory calls = new IPoolExposureExecutor.AutomatedCall[](
      1
    );
    calls[0] = call;
    return abi.encode(calls);
  }

  function _depositV3(
    address underlying,
    uint256 amount
  ) internal view returns (IPoolExposureExecutor.AutomatedCall memory) {
    return
      IPoolExposureExecutor.AutomatedCall({
        action: IPoolExposureExecutor.Action.DepositV3,
        source: address(0),
        destination: v3Pool,
        underlying: underlying,
        amount: amount
      });
  }

  function _call(
    IPoolExposureExecutor.Action action,
    address source,
    address destination
  ) internal view returns (IPoolExposureExecutor.AutomatedCall memory) {
    return
      IPoolExposureExecutor.AutomatedCall({
        action: action,
        source: source,
        destination: destination,
        underlying: usdc,
        amount: AMOUNT
      });
  }
}
