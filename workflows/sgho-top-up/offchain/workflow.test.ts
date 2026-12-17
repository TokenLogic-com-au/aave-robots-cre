import {describe, expect} from 'bun:test';
import {bigintToProtoBigInt, protoBigIntToBigint, TxStatus} from '@chainlink/cre-sdk';
import {EvmMock, newTestRuntime, test} from '@chainlink/cre-sdk/test';
import {
  bytesToHex,
  decodeFunctionData,
  encodeFunctionResult,
  hexToBytes,
  parseUnits,
  type Hex,
} from 'viem';

import {ISGhoTopUpReceiverABI} from '../../shared/offchain/abi/ISGhoTopUpReceiver';
import {chainSelectorOf, encodeCheckUpkeepResult} from '../../shared/offchain/testing/mocks';
import {configSchema, createReceiverHandler, encodeSlot, initWorkflow, STATUS} from './workflow';
import productionConfig from './config.production.json';

const CHAIN_NAME = 'ethereum-mainnet';
const CHAIN_SELECTOR = chainSelectorOf(CHAIN_NAME);
const RECEIVER = '0x1111111111111111111111111111111111111111' as Hex;
const FORWARDER = '0x0b93082D9b3C7C97fAcd250082899BAcf3af3885' as Hex;
const A_TOKEN = '0x18eFE565A5373f430e2F809b97De30335B3ad96A' as Hex;
// The test runtime fills report header byte i with i; the forwarder metadata is bytes 45-108.
const REPORT_METADATA = bytesToHex(Uint8Array.from({length: 64}, (_, i) => 45 + i));
const TX_HASH = ('0x' + 'cd'.repeat(32)) as Hex;
const REPORT = '0xbeef' as Hex;
const FINALIZED_BLOCK = 26_640_000n;
const SLOT = 1_765_000_000n;
const PAYLOAD = {scheduledExecutionTime: {seconds: SLOT, nanos: 0}};
const NETWORK = {chainName: CHAIN_NAME, isTestnet: false, receiver: RECEIVER};

const READY = {
  status: STATUS.indexOf('READY'),
  totalAssets: parseUnits('198349938', 18),
  ghoBalance: parseUnits('198111910', 18),
  targetRate: 450,
  buffer: parseUnits('48908', 18),
  amount: parseUnits('286936', 18),
  fundingType: 1,
  fundingAddress: A_TOKEN,
};

type TopUp = typeof READY;
type Call = {functionName: string; args: readonly unknown[]; blockNumber?: bigint};

function mockReceiver(evmMock: EvmMock, topUp: TopUp, upkeepNeeded = true): Call[] {
  const calls: Call[] = [];
  evmMock.headerByNumber = (req) => {
    expect(protoBigIntToBigint(req.blockNumber!)).toBe(-3n);
    return {header: {blockNumber: bigintToProtoBigInt(FINALIZED_BLOCK)}};
  };
  evmMock.callContract = (req) => {
    const {functionName, args} = decodeFunctionData({
      abi: ISGhoTopUpReceiverABI,
      data: bytesToHex(req.call!.data),
    });
    calls.push({
      functionName,
      args: args ?? [],
      blockNumber: req.blockNumber ? protoBigIntToBigint(req.blockNumber) : undefined,
    });
    const result = {
      getTopUp: () =>
        encodeFunctionResult({abi: ISGhoTopUpReceiverABI, functionName, result: topUp}),
      FORWARDER: () =>
        encodeFunctionResult({abi: ISGhoTopUpReceiverABI, functionName, result: FORWARDER}),
    }[functionName as string] as (() => Hex) | undefined;
    if (functionName === 'checkUpkeep') {
      return {data: encodeCheckUpkeepResult(upkeepNeeded, REPORT)};
    }
    if (!result) throw new Error(`unmocked ${functionName}`);
    return {data: hexToBytes(result())};
  };
  return calls;
}

function mockWrite(evmMock: EvmMock) {
  const written: {receiver?: string} = {};
  evmMock.estimateGas = () => ({gas: 400_000n});
  evmMock.writeReport = (input) => {
    written.receiver = input.receiver ? bytesToHex(input.receiver) : undefined;
    return {txStatus: TxStatus.SUCCESS, txHash: hexToBytes(TX_HASH)};
  };
  return written;
}

const handle = createReceiverHandler(NETWORK);
const run = (runtime = newTestRuntime()) => handle(runtime as never, PAYLOAD as never);

describe('sgho-top-up workflow', () => {
  test('logs the state and stops when the receiver is not ready', () => {
    const evmMock = EvmMock.testInstance(CHAIN_SELECTOR);
    const calls = mockReceiver(evmMock, {...READY, status: STATUS.indexOf('FUNDING_DELAY')});
    const written = mockWrite(evmMock);

    const runtime = newTestRuntime();
    expect(run(runtime)).toBe('No top-up: FUNDING_DELAY');
    expect(calls.map((c) => c.functionName)).toEqual(['getTopUp']);
    expect(written.receiver).toBeUndefined();
    const log = runtime.getLogs().find((l) => l.includes('status=FUNDING_DELAY'));
    expect(log).toContain(`block=${FINALIZED_BLOCK}`);
    expect(log).toContain('owed=198349938 held=198111910');
    expect(log).toContain('rate=450bps buffer=48908 topUp=286936');
  });

  test('reads the top-up and checkUpkeep at the finalized block, with the cron slot', () => {
    const evmMock = EvmMock.testInstance(CHAIN_SELECTOR);
    const calls = mockReceiver(evmMock, READY);
    mockWrite(evmMock);

    run();
    const byName = Object.fromEntries(calls.map((c) => [c.functionName, c]));
    expect(byName.getTopUp.blockNumber).toBe(FINALIZED_BLOCK);
    expect(byName.checkUpkeep.blockNumber).toBe(FINALIZED_BLOCK);
    expect(byName.checkUpkeep.args).toEqual([encodeSlot(SLOT)]);
  });

  test('estimates onReport as the forwarder with the signed report metadata, then writes', () => {
    const evmMock = EvmMock.testInstance(CHAIN_SELECTOR);
    mockReceiver(evmMock, READY);
    const written = mockWrite(evmMock);
    let from: Hex | undefined;
    let onReportArgs: readonly unknown[] | undefined;
    evmMock.estimateGas = (input) => {
      from = bytesToHex(input.msg!.from);
      onReportArgs = decodeFunctionData({
        abi: ISGhoTopUpReceiverABI,
        data: bytesToHex(input.msg!.data),
      }).args;
      return {gas: 400_000n};
    };

    const runtime = newTestRuntime();
    expect(run(runtime)).toBe(`funded ${READY.amount} from A_TOKEN ${A_TOKEN}, tx=${TX_HASH}`);
    expect(from?.toLowerCase()).toBe(FORWARDER.toLowerCase());
    expect(onReportArgs).toEqual([REPORT_METADATA, REPORT]);
    expect(written.receiver).toBe(RECEIVER);
    expect(
      runtime.getLogs().find((l) => l.includes('funded 286936 GHO from A_TOKEN')),
    ).toBeDefined();
  });

  test('does not write when checkUpkeep no longer needs a top-up', () => {
    const evmMock = EvmMock.testInstance(CHAIN_SELECTOR);
    mockReceiver(evmMock, READY, false);
    const written = mockWrite(evmMock);

    expect(run()).toBe('No top-up');
    expect(written.receiver).toBeUndefined();
  });

  test('does not write when the onReport estimate reverts', () => {
    const evmMock = EvmMock.testInstance(CHAIN_SELECTOR);
    mockReceiver(evmMock, READY);
    const written = mockWrite(evmMock);
    evmMock.estimateGas = () => {
      throw new Error('InvalidWorkflowId');
    };

    expect(run()).toBe('submit skipped');
    expect(written.receiver).toBeUndefined();
  });

  test('stops when the trigger has no cron slot', () => {
    const evmMock = EvmMock.testInstance(CHAIN_SELECTOR);
    const calls = mockReceiver(evmMock, READY);

    expect(handle(newTestRuntime() as never, {} as never)).toBe('No cron slot');
    expect(calls).toEqual([]);
  });
});

describe('config', () => {
  test('runs hourly on Ethereum', () => {
    const config = configSchema.parse(productionConfig);
    expect(config.schedule).toBe('0 0 * * * *');
    expect(config.evms.map((n) => n.chainName)).toEqual([CHAIN_NAME]);
  });

  test('registers a trigger only once the receiver is set', () => {
    const config = configSchema.parse(productionConfig);
    expect(initWorkflow(config).length).toBe(0);
    expect(initWorkflow({...config, evms: [NETWORK]}).length).toBe(1);
  });
});
