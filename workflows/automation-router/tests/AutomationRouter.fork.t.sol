// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Test} from 'forge-std/Test.sol';

import {AutomationRouter} from '../src/AutomationRouter.sol';
import {IAutomationRouter} from '../src/IAutomationRouter.sol';
import {DeployAutomationRouter} from '../scripts/DeployAutomationRouter.s.sol';

import {MockExecutor} from '../../shared/tests/mocks/MockExecutor.sol';

/// @dev The functions of Chainlink's KeystoneForwarder the test uses.
interface IKeystoneForwarder {
  function owner() external view returns (address);

  function setConfig(
    uint32 donId,
    uint32 configVersion,
    uint8 f,
    address[] calldata signers
  ) external;

  function report(
    address receiver,
    bytes calldata rawReport,
    bytes calldata reportContext,
    bytes[] calldata signatures
  ) external;
}

/// @dev Delivers reports to the router through the KeystoneForwarder deployed on Ethereum. The
/// owner of the forwarder registers a DON whose signers are test keys, so the test can sign its
/// own reports: the forwarder then verifies them and builds the metadata as it does in production.
contract AutomationRouterForkTest is Test {
  bytes32 internal constant ROUTE_ID = keccak256('job');
  bytes32 internal constant WORKFLOW_ID = keccak256('workflow');
  bytes10 internal constant WORKFLOW_NAME = bytes10('8d42521a92');
  bytes2 internal constant REPORT_ID = 0x0001;
  uint40 internal constant MAX_REPORT_AGE = 1 hours;
  bytes internal constant PAYLOAD = hex'c0ffee';

  // A DON id and config version the forwarder has no config for.
  uint32 internal constant DON_ID = type(uint32).max;
  uint32 internal constant DON_CONFIG_VERSION = 1;
  // With f = 1 the forwarder needs at least 4 signers and exactly 2 signatures per report.
  uint8 internal constant F = 1;
  uint256 internal constant SIGNERS = 4;

  IKeystoneForwarder internal forwarder;
  uint64 internal chainSelector;
  AutomationRouter internal router;
  MockExecutor internal executor;

  address internal owner = makeAddr('owner');
  address internal guardian = makeAddr('guardian');
  address internal workflowOwner = makeAddr('workflow-owner');
  address internal transmitter = makeAddr('transmitter');
  uint256[] internal signerKeys;

  function setUp() public {
    vm.createSelectFork(vm.envString('RPC_MAINNET'));

    DeployAutomationRouter deploy = new DeployAutomationRouter();
    forwarder = IKeystoneForwarder(deploy.ETHEREUM_FORWARDER());
    chainSelector = deploy.ETHEREUM_CHAIN_SELECTOR();

    router = new AutomationRouter(
      address(forwarder),
      chainSelector,
      makeAddr('collector'),
      owner,
      guardian
    );
    executor = new MockExecutor(address(router));
    vm.prank(owner);
    router.setRoute(
      ROUTE_ID,
      WORKFLOW_ID,
      workflowOwner,
      WORKFLOW_NAME,
      address(executor),
      MAX_REPORT_AGE
    );

    address[] memory signers = new address[](SIGNERS);
    for (uint256 i = 0; i < SIGNERS; ++i) {
      (address signer, uint256 key) = makeAddrAndKey(string.concat('signer-', vm.toString(i)));
      signers[i] = signer;
      signerKeys.push(key);
    }
    vm.prank(forwarder.owner());
    forwarder.setConfig(DON_ID, DON_CONFIG_VERSION, F, signers);

    skip(1 minutes);
  }

  function test_fork_onReport() public {
    uint40 slot = uint40(block.timestamp);

    vm.expectEmit(true, true, true, true, address(router));
    emit IAutomationRouter.ReportExecuted(ROUTE_ID, slot);
    _report(WORKFLOW_ID, WORKFLOW_NAME, workflowOwner, slot);

    assertEq(executor.calls(), 1, 'calls');
    assertEq(executor.lastPayload(), PAYLOAD, 'payload');
    assertEq(router.getRoute(ROUTE_ID).lastSlotTimestamp, slot, 'last slot');
  }

  function test_fork_onReport_rejectsAnotherWorkflowId() public {
    _report(keccak256('new-workflow'), WORKFLOW_NAME, workflowOwner, uint40(block.timestamp));
    _assertNotExecuted();
  }

  function test_fork_onReport_rejectsAnotherWorkflowName() public {
    _report(WORKFLOW_ID, bytes10('0000000000'), workflowOwner, uint40(block.timestamp));
    _assertNotExecuted();
  }

  function test_fork_onReport_rejectsAnotherWorkflowOwner() public {
    _report(WORKFLOW_ID, WORKFLOW_NAME, makeAddr('new-owner'), uint40(block.timestamp));
    _assertNotExecuted();
  }

  /// @dev The forwarder does not revert when the receiver does: it records the failed delivery.
  function _assertNotExecuted() internal view {
    assertEq(executor.calls(), 0, 'calls');
    assertLt(router.getRoute(ROUTE_ID).lastSlotTimestamp, block.timestamp, 'last slot');
  }

  /// @dev Signs a report of the workflow and sends it to the router through the forwarder.
  function _report(
    bytes32 workflowId,
    bytes10 workflowName,
    address workflowOwner_,
    uint40 slot
  ) internal {
    // The report header the forwarder parses: version, workflow execution id, timestamp, DON id,
    // DON config version, workflow id, workflow name, workflow owner and report id (109 bytes).
    bytes memory rawReport = abi.encodePacked(
      uint8(1),
      keccak256('execution'),
      uint32(block.timestamp),
      DON_ID,
      DON_CONFIG_VERSION,
      workflowId,
      workflowName,
      workflowOwner_,
      REPORT_ID,
      abi.encode(ROUTE_ID, chainSelector, slot, PAYLOAD)
    );
    bytes memory reportContext = new bytes(96);
    bytes32 hash = keccak256(abi.encodePacked(keccak256(rawReport), reportContext));

    bytes[] memory signatures = new bytes[](F + 1);
    for (uint256 i = 0; i < signatures.length; ++i) {
      (uint8 v, bytes32 r, bytes32 s) = vm.sign(signerKeys[i], hash);
      // `vm.sign` returns `v` as 27 or 28. The forwarder takes the recovery id (0 or 1) as the
      // last byte of a signature and adds 27 before `ecrecover`:
      // https://github.com/smartcontractkit/chainlink-evm/blob/b6427ea1f4847d640abdf24dbd6c6f01d7799d59/contracts/cre/src/v1/KeystoneForwarder.sol
      signatures[i] = abi.encodePacked(r, s, v - 27);
    }

    vm.prank(transmitter);
    forwarder.report(address(router), rawReport, reportContext, signatures);
  }
}
