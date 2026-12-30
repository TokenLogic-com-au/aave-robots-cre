// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {Test} from 'forge-std/Test.sol';

import {Ownable} from 'openzeppelin-contracts/contracts/access/Ownable.sol';

import {IExecutorBase} from 'aave-cre/IExecutorBase.sol';

import {MockToken} from '../../shared/tests/mocks/MockToken.sol';
import {SGhoTopUpExecutor} from '../src/SGhoTopUpExecutor.sol';
import {ISGhoTopUpExecutor} from '../src/ISGhoTopUpExecutor.sol';
import {IsGhoSteward} from '../src/IsGhoSteward.sol';
import {MockAToken, MockPool, MockSGho, MockSGhoSteward, MockVault} from './mocks/SGhoMocks.sol';

contract SGhoTopUpExecutorTest is Test {
  uint256 internal constant BUFFER_DAYS = 7;
  uint256 internal constant MIN_BUFFER_DAYS = 2;
  uint256 internal constant FUNDING_INTERVAL = 4 days;
  uint256 internal constant MAX_FUNDING = 1_000_000e18;

  // Owes 100M GHO at 5%, holds 99.99M.
  uint256 internal constant OWED = 100_000_000e18;
  uint16 internal constant RATE = 500;
  uint256 internal constant HELD = 99_990_000e18;
  // Seven and two days of yield: OWED * 5% * days / 365.
  uint256 internal constant BUFFER = 95_890_410958904109589041;
  uint256 internal constant MIN_BUFFER = 27_397_260273972602739726;
  // OWED + BUFFER - HELD.
  uint256 internal constant TOP_UP = 105_890_410958904109589041;

  SGhoTopUpExecutor internal executor;
  MockSGhoSteward internal steward;
  MockSGho internal sGho;
  MockToken internal gho;
  MockPool internal pool;
  MockAToken internal aToken;
  MockVault internal vault;

  address internal router = makeAddr('router');
  address internal collector = makeAddr('collector');
  address internal owner = makeAddr('owner');

  function setUp() public {
    vm.warp(30 days);

    gho = new MockToken();
    pool = new MockPool();
    aToken = new MockAToken(address(pool));
    pool.setReserveAToken(address(gho), address(aToken));
    vault = new MockVault(address(gho));
    sGho = new MockSGho();
    steward = new MockSGhoSteward(collector, address(sGho), address(gho), MAX_FUNDING);
    executor = _deploy(BUFFER_DAYS, address(aToken), address(vault));

    sGho.setTotalAssets(OWED);
    sGho.setTargetRate(RATE);
    deal(address(gho), address(sGho), HELD);
    deal(address(gho), collector, TOP_UP);
  }

  function test_constructor() public view {
    assertEq(executor.ROUTER(), router, 'router');
    assertEq(executor.STEWARD(), address(steward), 'steward');
    assertEq(executor.SGHO(), address(sGho), 'sGHO');
    assertEq(executor.GHO(), address(gho), 'GHO');
    assertEq(executor.COLLECTOR(), collector, 'collector');
    assertEq(executor.owner(), owner, 'owner');
    assertEq(executor.getBufferDays(), BUFFER_DAYS, 'buffer days');
    assertEq(executor.getMinBufferDays(), MIN_BUFFER_DAYS, 'min buffer days');
    assertEq(executor.getFundingInterval(), FUNDING_INTERVAL, 'funding interval');
    assertEq(executor.MAX_BUFFER_DAYS(), 7, 'max buffer days');
    assertEq(executor.MIN_FUNDING_INTERVAL(), 1 days, 'min funding interval');
    assertEq(executor.MAX_FUNDING_INTERVAL(), 7 days, 'max funding interval');
    assertEq(executor.FUNDING_A_TOKEN(), address(aToken), 'aToken');
    assertEq(executor.FUNDING_VAULT(), address(vault), 'vault');
  }

  function test_constructor_revertsWith_ZeroAddress_whenStewardIsZero() public {
    vm.expectRevert(IExecutorBase.ZeroAddress.selector);
    new SGhoTopUpExecutor(
      router,
      address(0),
      BUFFER_DAYS,
      MIN_BUFFER_DAYS,
      FUNDING_INTERVAL,
      address(aToken),
      address(vault),
      owner
    );
  }

  function test_constructor_revertsWith_ZeroAddress_whenFundingATokenIsZero() public {
    vm.expectRevert(IExecutorBase.ZeroAddress.selector);
    _deploy(BUFFER_DAYS, address(0), address(vault));
  }

  function test_constructor_revertsWith_ZeroAddress_whenFundingVaultIsZero() public {
    vm.expectRevert(IExecutorBase.ZeroAddress.selector);
    _deploy(BUFFER_DAYS, address(aToken), address(0));
  }

  function test_constructor_revertsWith_InvalidFundingSource_whenNotTheGhoAToken() public {
    MockAToken otherAToken = new MockAToken(address(pool));
    vm.expectRevert(ISGhoTopUpExecutor.InvalidFundingSource.selector);
    _deploy(BUFFER_DAYS, address(otherAToken), address(vault));
  }

  function test_constructor_revertsWith_InvalidFundingSource_whenNotAGhoVault() public {
    MockVault otherVault = new MockVault(address(aToken));
    vm.expectRevert(ISGhoTopUpExecutor.InvalidFundingSource.selector);
    _deploy(BUFFER_DAYS, address(aToken), address(otherVault));
  }

  function test_constructor_revertsWith_InvalidFundingSource_whenTheVaultIsSGho() public {
    vm.expectRevert(ISGhoTopUpExecutor.InvalidFundingSource.selector);
    _deploy(BUFFER_DAYS, address(aToken), address(sGho));
  }

  function test_constructor_revertsWith_InvalidBufferDays_whenAboveMaxBufferDays() public {
    vm.expectRevert(ISGhoTopUpExecutor.InvalidBufferDays.selector);
    _deploy(8, address(aToken), address(vault));
  }

  function test_constructor_revertsWith_InvalidMinBufferDays_whenNotBelowBufferDays() public {
    vm.expectRevert(ISGhoTopUpExecutor.InvalidMinBufferDays.selector);
    _deploy(MIN_BUFFER_DAYS, address(aToken), address(vault));
  }

  function test_constructor_revertsWith_InvalidFundingInterval() public {
    vm.expectRevert(ISGhoTopUpExecutor.InvalidFundingInterval.selector);
    new SGhoTopUpExecutor(
      router,
      address(steward),
      BUFFER_DAYS,
      MIN_BUFFER_DAYS,
      0,
      address(aToken),
      address(vault),
      owner
    );
  }

  function test_fuzz_constructor(uint256 bufferDays) public {
    bufferDays = bound(bufferDays, 3, 7);
    assertEq(
      _deploy(bufferDays, address(aToken), address(vault)).getBufferDays(),
      bufferDays,
      'buffer days'
    );
  }

  function test_fuzz_setBufferDays(uint256 bufferDays) public {
    bufferDays = bound(bufferDays, MIN_BUFFER_DAYS + 1, BUFFER_DAYS - 1);
    vm.expectEmit(address(executor));
    emit ISGhoTopUpExecutor.BufferDaysSet(bufferDays);
    vm.prank(owner);
    executor.setBufferDays(bufferDays);
    assertEq(executor.getBufferDays(), bufferDays, 'buffer days');
  }

  function test_setBufferDays_changesTheTopUp() public {
    vm.prank(owner);
    executor.setBufferDays(3);
    // Three days of yield: OWED * 5% * 3 / 365.
    _assertTopUp(OWED + 41_095_890410958904109589 - HELD, address(gho));
  }

  function test_setBufferDays_revertsWith_OwnableUnauthorizedAccount() public {
    _expectUnauthorized();
    executor.setBufferDays(5);
  }

  function test_setBufferDays_revertsWith_InvalidBufferDays() public {
    vm.startPrank(owner);
    vm.expectRevert(ISGhoTopUpExecutor.InvalidBufferDays.selector);
    executor.setBufferDays(MIN_BUFFER_DAYS);
    vm.expectRevert(ISGhoTopUpExecutor.InvalidBufferDays.selector);
    executor.setBufferDays(8);
  }

  function test_setBufferDays_revertsWith_BufferDaysUnchanged() public {
    vm.prank(owner);
    vm.expectRevert(ISGhoTopUpExecutor.BufferDaysUnchanged.selector);
    executor.setBufferDays(BUFFER_DAYS);
  }

  function test_fuzz_setMinBufferDays(uint256 minBufferDays) public {
    minBufferDays = bound(minBufferDays, 1, BUFFER_DAYS - 1);
    vm.assume(minBufferDays != MIN_BUFFER_DAYS);
    vm.expectEmit(address(executor));
    emit ISGhoTopUpExecutor.MinBufferDaysSet(minBufferDays);
    vm.prank(owner);
    executor.setMinBufferDays(minBufferDays);
    assertEq(executor.getMinBufferDays(), minBufferDays, 'min buffer days');
  }

  function test_setMinBufferDays_changesTheEarlyTopUp() public {
    deal(address(gho), collector, BUFFER);
    deal(address(gho), address(sGho), OWED + MIN_BUFFER);
    steward.fundSGho(1);
    skip(1 days);
    _assertNoTopUp();

    vm.prank(owner);
    executor.setMinBufferDays(3);
    _assertTopUp(BUFFER - MIN_BUFFER, address(gho));
  }

  function test_setMinBufferDays_revertsWith_OwnableUnauthorizedAccount() public {
    _expectUnauthorized();
    executor.setMinBufferDays(3);
  }

  function test_setMinBufferDays_revertsWith_InvalidMinBufferDays() public {
    vm.startPrank(owner);
    vm.expectRevert(ISGhoTopUpExecutor.InvalidMinBufferDays.selector);
    executor.setMinBufferDays(0);
    vm.expectRevert(ISGhoTopUpExecutor.InvalidMinBufferDays.selector);
    executor.setMinBufferDays(BUFFER_DAYS);
  }

  function test_setMinBufferDays_revertsWith_MinBufferDaysUnchanged() public {
    vm.prank(owner);
    vm.expectRevert(ISGhoTopUpExecutor.MinBufferDaysUnchanged.selector);
    executor.setMinBufferDays(MIN_BUFFER_DAYS);
  }

  function test_fuzz_setFundingInterval(uint256 fundingInterval) public {
    fundingInterval = bound(fundingInterval, 1 days, 7 days);
    vm.assume(fundingInterval != FUNDING_INTERVAL);
    vm.expectEmit(address(executor));
    emit ISGhoTopUpExecutor.FundingIntervalSet(fundingInterval);
    vm.prank(owner);
    executor.setFundingInterval(fundingInterval);
    assertEq(executor.getFundingInterval(), fundingInterval, 'funding interval');
  }

  function test_setFundingInterval_changesTheRegularTopUp() public {
    deal(address(gho), collector, BUFFER);
    deal(address(gho), address(sGho), OWED + MIN_BUFFER);
    steward.fundSGho(1);
    vm.prank(owner);
    executor.setFundingInterval(2 days);

    skip(2 days - 1);
    _assertNoTopUp();
    skip(1);
    _assertTopUp(BUFFER - MIN_BUFFER, address(gho));
  }

  function test_setFundingInterval_revertsWith_OwnableUnauthorizedAccount() public {
    _expectUnauthorized();
    executor.setFundingInterval(2 days);
  }

  function test_setFundingInterval_revertsWith_InvalidFundingInterval() public {
    vm.startPrank(owner);
    vm.expectRevert(ISGhoTopUpExecutor.InvalidFundingInterval.selector);
    executor.setFundingInterval(1 days - 1);
    vm.expectRevert(ISGhoTopUpExecutor.InvalidFundingInterval.selector);
    executor.setFundingInterval(7 days + 1);
  }

  function test_setFundingInterval_revertsWith_FundingIntervalUnchanged() public {
    vm.prank(owner);
    vm.expectRevert(ISGhoTopUpExecutor.FundingIntervalUnchanged.selector);
    executor.setFundingInterval(FUNDING_INTERVAL);
  }

  function test_setCollectorFloor() public {
    address[3] memory sources = [address(gho), address(aToken), address(vault)];
    vm.startPrank(owner);
    for (uint256 i = 0; i < sources.length; i++) {
      assertEq(executor.getCollectorFloor(sources[i]), 0, 'initial floor');
      vm.expectEmit(address(executor));
      emit ISGhoTopUpExecutor.CollectorFloorSet(sources[i], i + 1);
      executor.setCollectorFloor(sources[i], i + 1);
    }
    for (uint256 i = 0; i < sources.length; i++) {
      assertEq(executor.getCollectorFloor(sources[i]), i + 1, 'floor');
    }
  }

  function test_setCollectorFloor_revertsWith_OwnableUnauthorizedAccount() public {
    _expectUnauthorized();
    executor.setCollectorFloor(address(gho), 1);
  }

  function test_fuzz_setCollectorFloor_revertsWith_InvalidFundingSource(address source) public {
    vm.assume(source != address(gho) && source != address(aToken) && source != address(vault));
    vm.prank(owner);
    vm.expectRevert(ISGhoTopUpExecutor.InvalidFundingSource.selector);
    executor.setCollectorFloor(source, 1);
  }

  function test_setCollectorFloor_revertsWith_CollectorFloorUnchanged() public {
    vm.prank(owner);
    vm.expectRevert(ISGhoTopUpExecutor.CollectorFloorUnchanged.selector);
    executor.setCollectorFloor(address(gho), 0);
  }

  function test_getTopUp() public view {
    _assertTopUp(TOP_UP, address(gho));
  }

  function test_getTopUp_isZero_whenSGhoIsPaused() public {
    sGho.setPaused(true);
    _assertNoTopUp();
  }

  function test_getTopUp_isZero_whenSGhoHoldsTheBuffer() public {
    deal(address(gho), address(sGho), OWED + BUFFER);
    _assertNoTopUp();

    deal(address(gho), address(sGho), OWED + BUFFER - 1);
    _assertTopUp(1, address(gho));
  }

  function test_getTopUp_isZero_untilTheMinimumFundingDelay() public {
    steward.fundSGho(1);
    skip(1 days - 1);
    _assertNoTopUp();

    skip(1);
    _assertTopUp(TOP_UP, address(gho));
  }

  function test_getTopUp_isZero_untilTheFundingInterval() public {
    deal(address(gho), address(sGho), OWED + MIN_BUFFER);
    deal(address(gho), collector, BUFFER);
    steward.fundSGho(1);
    skip(4 days - 1);
    _assertNoTopUp();

    skip(1);
    _assertTopUp(BUFFER - MIN_BUFFER, address(gho));
  }

  function test_getTopUp_isDueBeforeTheFundingInterval_whenBelowMinBufferDays() public {
    deal(address(gho), collector, BUFFER);
    steward.fundSGho(1);
    skip(1 days);

    deal(address(gho), address(sGho), OWED + MIN_BUFFER);
    _assertNoTopUp();

    deal(address(gho), address(sGho), OWED + MIN_BUFFER - 1);
    _assertTopUp(BUFFER - MIN_BUFFER + 1, address(gho));
  }

  function test_getTopUp_capsTheAmountAtTheMaxFundingAmount() public {
    steward.setMaxFundingAmount(TOP_UP - 1);
    _assertTopUp(TOP_UP - 1, address(gho));
  }

  function test_getTopUp_isZero_whenTheMaxFundingAmountIsZero() public {
    steward.setMaxFundingAmount(0);
    _assertNoTopUp();
  }

  function test_getTopUp_usesTheAToken_whenTheGhoIsShort() public {
    deal(address(gho), collector, TOP_UP - 1);
    _fundAToken(TOP_UP, TOP_UP);
    vault.setMaxWithdraw(collector, TOP_UP);
    _assertTopUp(TOP_UP, address(aToken));
  }

  function test_getTopUp_usesTheVault_whenTheATokenIsShort() public {
    deal(address(gho), collector, 0);
    _fundAToken(TOP_UP - 1, TOP_UP);
    vault.setMaxWithdraw(collector, TOP_UP);
    _assertTopUp(TOP_UP, address(vault));
  }

  function test_getTopUp_usesTheVault_whenThePoolLacksLiquidity() public {
    deal(address(gho), collector, 0);
    _fundAToken(TOP_UP, TOP_UP - 1);
    vault.setMaxWithdraw(collector, TOP_UP);
    _assertTopUp(TOP_UP, address(vault));
  }

  function test_getTopUp_usesTheVault_whenThePoolIsPaused() public {
    deal(address(gho), collector, 0);
    _fundAToken(TOP_UP, TOP_UP);
    vault.setMaxWithdraw(collector, TOP_UP);
    _assertTopUp(TOP_UP, address(aToken));

    pool.setPaused(address(gho), true);
    _assertTopUp(TOP_UP, address(vault));
  }

  function test_getTopUp_leavesTheFloorOfTheGho() public {
    _setFloor(address(gho), 70_000e18);
    deal(address(gho), collector, TOP_UP + 70_000e18);
    _assertTopUp(TOP_UP, address(gho));

    deal(address(gho), collector, TOP_UP + 70_000e18 - 1);
    _assertTopUp(TOP_UP, address(0));
  }

  function test_getTopUp_leavesTheFloorOfTheAToken() public {
    _setFloor(address(aToken), 70_000e18);
    deal(address(gho), collector, 0);
    _fundAToken(TOP_UP + 70_000e18, TOP_UP);
    _assertTopUp(TOP_UP, address(aToken));

    _fundAToken(TOP_UP + 70_000e18 - 1, TOP_UP);
    _assertTopUp(TOP_UP, address(0));
  }

  function test_getTopUp_leavesTheFloorOfTheVault() public {
    _setFloor(address(vault), 70_000e18);
    deal(address(gho), collector, 0);
    vault.setMaxWithdraw(collector, TOP_UP + 70_000e18);
    _assertTopUp(TOP_UP, address(vault));

    vault.setMaxWithdraw(collector, TOP_UP + 70_000e18 - 1);
    _assertTopUp(TOP_UP, address(0));
  }

  function test_fuzz_getTopUp_skipsASourceBelowItsFloor(uint256 floor) public {
    floor = bound(floor, 1, type(uint256).max);
    _setFloor(address(gho), floor);
    vault.setMaxWithdraw(collector, TOP_UP);
    _assertTopUp(TOP_UP, address(vault));
  }

  function test_getTopUp_hasNoSource_whenNoneCoversTheAmount() public {
    deal(address(gho), collector, TOP_UP - 1);
    _fundAToken(TOP_UP - 1, TOP_UP);
    vault.setMaxWithdraw(collector, TOP_UP - 1);
    _assertTopUp(TOP_UP, address(0));
  }

  function test_fuzz_getTopUp(uint256 owed, uint16 rate, uint256 held, uint256 maxFunding) public {
    owed = bound(owed, 0, 1e30);
    rate = uint16(bound(rate, 0, 50_00));
    held = bound(held, 0, 2e30);
    maxFunding = bound(maxFunding, 0, 1e30);
    sGho.setTotalAssets(owed);
    sGho.setTargetRate(rate);
    steward.setMaxFundingAmount(maxFunding);
    deal(address(gho), address(sGho), held);
    deal(address(gho), collector, type(uint128).max);

    // The steward has never funded, so a top-up is due whenever sGHO lacks GHO.
    uint256 target = owed + (owed * rate * BUFFER_DAYS) / 3_650_000;
    uint256 expected = target > held ? target - held : 0;
    if (expected > maxFunding) expected = maxFunding;

    (uint256 amount, address source) = executor.getTopUp();
    assertEq(amount, expected, 'amount');
    assertEq(source, expected == 0 ? address(0) : address(gho), 'source');
  }

  function test_execute() public {
    vm.expectCall(address(steward), abi.encodeCall(IsGhoSteward.fundSGho, (TOP_UP)));
    _execute('');
  }

  function test_execute_fundsFromTheAToken() public {
    deal(address(gho), collector, 0);
    _fundAToken(TOP_UP, TOP_UP);
    vm.expectCall(
      address(steward),
      abi.encodeCall(IsGhoSteward.fundSGhoFromAToken, (address(aToken), TOP_UP))
    );
    _execute('');
  }

  function test_execute_fundsFromTheVault() public {
    deal(address(gho), collector, 0);
    vault.setMaxWithdraw(collector, TOP_UP);
    vm.expectCall(
      address(steward),
      abi.encodeCall(IsGhoSteward.fundSGhoFromVault, (address(vault), TOP_UP))
    );
    _execute('');
  }

  function test_fuzz_execute_ignoresThePayload(bytes memory payload) public {
    vm.expectCall(address(steward), abi.encodeCall(IsGhoSteward.fundSGho, (TOP_UP)));
    _execute(payload);
  }

  function test_execute_revertsWith_NoTopUpDue() public {
    deal(address(gho), address(sGho), OWED + BUFFER);
    vm.expectRevert(ISGhoTopUpExecutor.NoTopUpDue.selector);
    _execute('');
  }

  function test_execute_revertsWith_InsufficientFunds() public {
    deal(address(gho), collector, TOP_UP - 1);
    vm.expectRevert(ISGhoTopUpExecutor.InsufficientFunds.selector);
    _execute('');
  }

  function _deploy(
    uint256 bufferDays,
    address fundingAToken,
    address fundingVault
  ) internal returns (SGhoTopUpExecutor) {
    return
      new SGhoTopUpExecutor(
        router,
        address(steward),
        bufferDays,
        MIN_BUFFER_DAYS,
        FUNDING_INTERVAL,
        fundingAToken,
        fundingVault,
        owner
      );
  }

  function _expectUnauthorized() internal {
    vm.expectRevert(
      abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, address(this))
    );
  }

  function _execute(bytes memory payload) internal {
    vm.prank(router);
    executor.execute(payload);
  }

  function _setFloor(address source, uint256 floor) internal {
    vm.prank(owner);
    executor.setCollectorFloor(source, floor);
  }

  /// @dev Gives the Collector aTokens and the pool GHO to withdraw.
  function _fundAToken(uint256 collectorBalance, uint256 poolLiquidity) internal {
    deal(address(aToken), collector, collectorBalance);
    pool.setVirtualUnderlyingBalance(address(gho), uint128(poolLiquidity));
  }

  function _assertNoTopUp() internal view {
    _assertTopUp(0, address(0));
  }

  function _assertTopUp(uint256 expectedAmount, address expectedSource) internal view {
    (uint256 amount, address source) = executor.getTopUp();
    assertEq(amount, expectedAmount, 'amount');
    assertEq(source, expectedSource, 'source');
  }
}
