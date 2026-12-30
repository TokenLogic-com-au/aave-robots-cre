import {describe, expect} from 'bun:test';
import {protoBigIntToBigint, TxStatus, type ProtoBigInt} from '@chainlink/cre-sdk';
import {EVM_PB} from '@chainlink/cre-sdk/pb';
import {EvmMock, newTestRuntime, test} from '@chainlink/cre-sdk/test';
import {bytesToHex, zeroAddress, type Hex} from 'viem';

import {
  estimateOnReport,
  fitsWriteQuota,
  requiredWriteGas,
  shouldSubmit,
  submitReport,
} from '../checkUpkeep';
import {MAX_WRITE_GAS, WRITE_OVERHEAD_GAS} from '../constants';
import {
  chainSelectorOf,
  checkUpkeepMock,
  mockWrite,
  robotErrorOf,
  testEvmClient,
  TEST_REPORT_METADATA,
  TEST_TX_HASH,
  writeSuccess,
  type CallContractInput,
} from '../testing/mocks';

// Largest estimates with estimate * 64 / 63 + WRITE_OVERHEAD_GAS within the default quota
// (MAX_WRITE_GAS) and within Ethereum's.
const MAX_ESTIMATE = 9_597_657n;
const ETHEREUM_MAX_ESTIMATE = 15_503_907n;

const CHAIN_NAME = 'ethereum-mainnet';
const CHAIN_SELECTOR = chainSelectorOf(CHAIN_NAME);
const RECEIVER = '0x1111111111111111111111111111111111111111' as Hex;
const FORWARDER = '0x2222222222222222222222222222222222222222' as Hex;
const WORKFLOW_ID = ('0x' + '33'.repeat(32)) as Hex;
const PERFORM_DATA = '0xdeadbeef' as Hex;
const LABEL = 'test';
const evmClient = () => testEvmClient(CHAIN_NAME);

describe('shouldSubmit', () => {
  test('returns performData when upkeep is needed', () => {
    const evmMock = EvmMock.testInstance(CHAIN_SELECTOR);
    let checkData: Hex | undefined;
    evmMock.callContract = checkUpkeepMock(true, PERFORM_DATA, (d) => (checkData = d));

    const runtime = newTestRuntime();
    expect(shouldSubmit(runtime, evmClient(), RECEIVER, '0x1234', LABEL)).toBe(PERFORM_DATA);
    expect(checkData).toBe('0x1234');
  });

  test('returns null when upkeep is not needed', () => {
    EvmMock.testInstance(CHAIN_SELECTOR).callContract = checkUpkeepMock(false);
    expect(shouldSubmit(newTestRuntime(), evmClient(), RECEIVER, '0x', LABEL)).toBeNull();
  });

  test('throws CHECK_UPKEEP_FAILED when the checkUpkeep call fails', () => {
    EvmMock.testInstance(CHAIN_SELECTOR).callContract = () => {
      throw new Error('boom');
    };
    const error = robotErrorOf(() =>
      shouldSubmit(newTestRuntime(), evmClient(), RECEIVER, '0x', LABEL),
    );
    expect(error.code).toBe('CHECK_UPKEEP_FAILED');
    expect(error.message).toMatch(/^\[test\] CHECK_UPKEEP_FAILED: checkUpkeep call failed: .*boom/);
  });

  test('throws CHECK_UPKEEP_FAILED when checkUpkeep returns no data', () => {
    EvmMock.testInstance(CHAIN_SELECTOR).callContract = () => ({data: new Uint8Array()});
    const error = robotErrorOf(() =>
      shouldSubmit(newTestRuntime(), evmClient(), RECEIVER, '0x', LABEL),
    );
    expect(error.code).toBe('CHECK_UPKEEP_FAILED');
    expect(error.message).toContain('checkUpkeep returned no data');
  });

  test('reads at the latest block by default', () => {
    const evmMock = EvmMock.testInstance(CHAIN_SELECTOR);
    let blockNumber: ProtoBigInt | undefined;
    evmMock.callContract = (req: CallContractInput & {blockNumber?: ProtoBigInt}) => {
      blockNumber = req.blockNumber;
      return checkUpkeepMock(true, PERFORM_DATA)(req);
    };

    shouldSubmit(newTestRuntime(), evmClient(), RECEIVER, '0x', LABEL);
    expect(blockNumber).toBeUndefined();
  });

  test('reads at the last finalized block when asked', () => {
    const evmMock = EvmMock.testInstance(CHAIN_SELECTOR);
    let blockNumber: ProtoBigInt | undefined;
    evmMock.callContract = (req: CallContractInput & {blockNumber?: ProtoBigInt}) => {
      blockNumber = req.blockNumber;
      return checkUpkeepMock(true, PERFORM_DATA)(req);
    };

    shouldSubmit(newTestRuntime(), evmClient(), RECEIVER, '0x', LABEL, 'finalized');
    // The SDK tags the last finalized block as -3.
    expect(blockNumber!.sign).toBe(-1n);
    expect(blockNumber!.absVal).toEqual(Uint8Array.of(3));
  });

  test('reads at the given block number', () => {
    const evmMock = EvmMock.testInstance(CHAIN_SELECTOR);
    let blockNumber: ProtoBigInt | undefined;
    evmMock.callContract = (req: CallContractInput & {blockNumber?: ProtoBigInt}) => {
      blockNumber = req.blockNumber;
      return checkUpkeepMock(true, PERFORM_DATA)(req);
    };

    shouldSubmit(newTestRuntime(), evmClient(), RECEIVER, '0x', LABEL, 1234n);
    expect(protoBigIntToBigint(blockNumber!)).toBe(1234n);
  });
});

describe('estimateOnReport', () => {
  test('estimates onReport as the zero address with empty metadata by default', () => {
    const {estimates} = mockWrite(EvmMock.testInstance(CHAIN_SELECTOR));

    expect(estimateOnReport(newTestRuntime(), evmClient(), RECEIVER, PERFORM_DATA, LABEL)).toBe(
      100_000n,
    );
    expect(estimates).toEqual([
      {from: zeroAddress, to: RECEIVER, metadata: '0x', report: PERFORM_DATA},
    ]);
  });

  test('estimates as `from` with `metadata`', () => {
    const {estimates} = mockWrite(EvmMock.testInstance(CHAIN_SELECTOR));

    estimateOnReport(newTestRuntime(), evmClient(), RECEIVER, PERFORM_DATA, LABEL, {
      from: FORWARDER,
      metadata: WORKFLOW_ID,
    });
    expect(estimates).toEqual([
      {from: FORWARDER, to: RECEIVER, metadata: WORKFLOW_ID, report: PERFORM_DATA},
    ]);
  });

  test('throws ESTIMATE_REVERTED when the estimate reverts', () => {
    EvmMock.testInstance(CHAIN_SELECTOR).estimateGas = () => {
      throw new Error('NoActionCanBePerformed');
    };
    const error = robotErrorOf(() =>
      estimateOnReport(newTestRuntime(), evmClient(), RECEIVER, PERFORM_DATA, LABEL),
    );
    expect(error.code).toBe('ESTIMATE_REVERTED');
    expect(error.message).toMatch(/onReport estimate failed: .*NoActionCanBePerformed/);
  });
});

describe('fitsWriteQuota', () => {
  test('adds the forwarder overhead and the 1/64 it keeps back', () => {
    expect(requiredWriteGas(63_000n)).toBe(64_000n + WRITE_OVERHEAD_GAS);
  });

  test('accepts up to the largest estimate that fits MAX_WRITE_GAS', () => {
    expect(fitsWriteQuota(MAX_ESTIMATE)).toBe(true);
    expect(fitsWriteQuota(MAX_ESTIMATE + 1n)).toBe(false);
  });

  test('checks against a custom gas limit', () => {
    expect(fitsWriteQuota(63_000n, 64_000n + WRITE_OVERHEAD_GAS)).toBe(true);
    expect(fitsWriteQuota(63_001n, 64_000n + WRITE_OVERHEAD_GAS)).toBe(false);
  });
});

describe('submitReport', () => {
  test('writes the report to the receiver with the DON default gas limit and returns the tx hash', () => {
    const {writes} = mockWrite(EvmMock.testInstance(CHAIN_SELECTOR), {gas: ETHEREUM_MAX_ESTIMATE});

    expect(submitReport(newTestRuntime(), evmClient(), RECEIVER, PERFORM_DATA, LABEL)).toBe(
      TEST_TX_HASH,
    );
    expect(writes).toEqual([{receiver: RECEIVER}]);
  });

  test('estimates as `from` with the signed report metadata and writes with a custom gas limit', () => {
    const {estimates, writes} = mockWrite(EvmMock.testInstance(CHAIN_SELECTOR));

    submitReport(newTestRuntime(), evmClient(), RECEIVER, PERFORM_DATA, LABEL, {
      from: FORWARDER,
      gasLimit: 5_000_000n,
    });
    expect(estimates).toEqual([
      {from: FORWARDER, to: RECEIVER, metadata: TEST_REPORT_METADATA, report: PERFORM_DATA},
    ]);
    expect(writes).toEqual([{receiver: RECEIVER, gasLimit: 5_000_000n}]);
  });

  test('signs performData as the report payload', () => {
    const evmMock = EvmMock.testInstance(CHAIN_SELECTOR);
    mockWrite(evmMock);
    let rawReport: Uint8Array | undefined;
    evmMock.writeReport = (input) => {
      rawReport = input.report!.rawReport;
      return writeSuccess() as never;
    };

    submitReport(newTestRuntime(), evmClient(), RECEIVER, PERFORM_DATA, LABEL);
    expect(bytesToHex(rawReport!).endsWith(PERFORM_DATA.slice(2))).toBe(true);
  });

  test('throws ESTIMATE_REVERTED without writing when the estimate reverts', () => {
    const evmMock = EvmMock.testInstance(CHAIN_SELECTOR);
    const {writes} = mockWrite(evmMock);
    evmMock.estimateGas = () => {
      throw new Error('stale');
    };

    const error = robotErrorOf(() =>
      submitReport(newTestRuntime(), evmClient(), RECEIVER, PERFORM_DATA, LABEL),
    );
    expect(error.code).toBe('ESTIMATE_REVERTED');
    expect(writes).toEqual([]);
  });

  test('throws EXCEEDS_WRITE_QUOTA without writing when the estimate exceeds the quota', () => {
    const {writes} = mockWrite(EvmMock.testInstance(CHAIN_SELECTOR), {
      gas: ETHEREUM_MAX_ESTIMATE + 1n,
    });

    const error = robotErrorOf(() =>
      submitReport(newTestRuntime(), evmClient(), RECEIVER, PERFORM_DATA, LABEL),
    );
    expect(error.code).toBe('EXCEEDS_WRITE_QUOTA');
    expect(writes).toEqual([]);
  });

  test('throws without writing when the estimate exceeds a custom gas limit', () => {
    const {writes} = mockWrite(EvmMock.testInstance(CHAIN_SELECTOR), {gas: 5_000_000n});

    const error = robotErrorOf(() =>
      submitReport(newTestRuntime(), evmClient(), RECEIVER, PERFORM_DATA, LABEL, {
        gasLimit: 1_000_000n,
      }),
    );
    expect(error.code).toBe('EXCEEDS_WRITE_QUOTA');
    expect(error.message).toContain('exceeds max write gas 1000000');
    expect(writes).toEqual([]);
  });

  test('applies the default quota on chains Chainlink did not raise', () => {
    const avalanche = 'avalanche-mainnet';
    const {writes} = mockWrite(EvmMock.testInstance(chainSelectorOf(avalanche)), {
      gas: MAX_ESTIMATE + 1n,
    });

    const client = testEvmClient(avalanche);
    const error = robotErrorOf(() =>
      submitReport(newTestRuntime(), client, RECEIVER, PERFORM_DATA, LABEL),
    );
    expect(error.code).toBe('EXCEEDS_WRITE_QUOTA');
    expect(error.message).toContain(`exceeds max write gas ${MAX_WRITE_GAS}`);
    expect(writes).toEqual([]);
  });

  test('throws WRITE_FAILED when the tx fails', () => {
    const evmMock = EvmMock.testInstance(CHAIN_SELECTOR);
    mockWrite(evmMock);
    evmMock.writeReport = () => ({txStatus: TxStatus.REVERTED, errorMessage: 'out of gas'});

    const error = robotErrorOf(() =>
      submitReport(newTestRuntime(), evmClient(), RECEIVER, PERFORM_DATA, LABEL),
    );
    expect(error.code).toBe('WRITE_FAILED');
    expect(error.message).toContain('out of gas');
  });

  test('throws WRITE_FAILED when the tx has no hash', () => {
    const evmMock = EvmMock.testInstance(CHAIN_SELECTOR);
    mockWrite(evmMock);
    evmMock.writeReport = () => ({txStatus: TxStatus.SUCCESS, txHash: new Uint8Array()});

    const error = robotErrorOf(() =>
      submitReport(newTestRuntime(), evmClient(), RECEIVER, PERFORM_DATA, LABEL),
    );
    expect(error.code).toBe('WRITE_FAILED');
    expect(error.message).toContain('no txHash');
  });

  test('throws REPORT_REVERTED when onReport reverts inside the forwarder tx', () => {
    const evmMock = EvmMock.testInstance(CHAIN_SELECTOR);
    mockWrite(evmMock);
    evmMock.writeReport = () => ({
      ...writeSuccess(),
      receiverContractExecutionStatus: EVM_PB.ReceiverContractExecutionStatus.REVERTED,
    });

    const error = robotErrorOf(() =>
      submitReport(newTestRuntime(), evmClient(), RECEIVER, PERFORM_DATA, LABEL),
    );
    expect(error.code).toBe('REPORT_REVERTED');
    expect(error.message).toBe(`[test] REPORT_REVERTED: onReport reverted in tx ${TEST_TX_HASH}`);
  });
});
