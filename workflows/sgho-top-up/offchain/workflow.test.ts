import {describe, expect} from 'bun:test';
import {bigintToProtoBigInt, protoBigIntToBigint} from '@chainlink/cre-sdk';
import {EvmMock, newTestRuntime, test} from '@chainlink/cre-sdk/test';
import {
  bytesToHex,
  decodeFunctionData,
  encodeFunctionResult,
  hexToBytes,
  keccak256,
  parseAbi,
  parseUnits,
  toHex,
  type Hex,
} from 'viem';

import {IAaveCREReceiverABI} from '../../shared/offchain/abi/IAaveCREReceiver';
import {ISGhoTopUpExecutorABI} from '../../shared/offchain/abi/ISGhoTopUpExecutor';
import {encodeRouterReport} from '../../shared/offchain/router';
import {
  chainSelectorOf,
  encodeCheckUpkeepResult,
  mockWrite,
  robotErrorOf,
  TEST_REPORT_METADATA,
  TEST_TX_HASH,
} from '../../shared/offchain/testing/mocks';
import {configSchema, createExecutorHandler, initWorkflow, STATUS} from './workflow';
import productionConfig from './config.production.json';

const CHAIN_NAME = 'ethereum-mainnet';
const CHAIN_SELECTOR = chainSelectorOf(CHAIN_NAME);
const EXECUTOR = '0x1111111111111111111111111111111111111111' as Hex;
const ROUTER = '0x2222222222222222222222222222222222222222' as Hex;
const FORWARDER = '0x3333333333333333333333333333333333333333' as Hex;
const A_TOKEN = '0x18eFE565A5373f430e2F809b97De30335B3ad96A' as Hex;
const REQUEST = '0xbeef' as Hex;
const FINALIZED_BLOCK = 26_640_000n;
const SLOT = 1_765_000_000n;
const PAYLOAD = {scheduledExecutionTime: {seconds: SLOT, nanos: 0}};
const NETWORK = {chainName: CHAIN_NAME, isTestnet: false, receiver: EXECUTOR};

// Every view the workflow calls, on the executor and on the router.
const ABI = [
  ...ISGhoTopUpExecutorABI,
  ...IAaveCREReceiverABI,
  ...parseAbi([
    'function ROUTER() view returns (address)',
    'function forwarder() view returns (address)',
    'function CHAIN_SELECTOR() view returns (uint64)',
  ]),
];

const READY = {
  status: STATUS.indexOf('READY'),
  totalAssets: parseUnits('198349938', 18),
  ghoBalance: parseUnits('198111910', 18),
  targetRate: 450,
  buffer: parseUnits('48908', 18),
  gap: parseUnits('286936', 18),
  amount: parseUnits('286936', 18),
  maxFundingAmount: parseUnits('500000', 18),
  lastFundingTimestamp: 1_764_900_000n,
  fundingType: 1,
  fundingAddress: A_TOKEN,
};

type TopUp = typeof READY;
type Call = {to: Hex; functionName: string; args: readonly unknown[]; blockNumber?: bigint};

function mockChain(evmMock: EvmMock, topUp: TopUp, upkeepNeeded = true): Call[] {
  const calls: Call[] = [];
  evmMock.headerByNumber = (req) => {
    expect(protoBigIntToBigint(req.blockNumber!)).toBe(-3n);
    return {header: {blockNumber: bigintToProtoBigInt(FINALIZED_BLOCK)}};
  };
  evmMock.callContract = (req) => {
    const {functionName, args} = decodeFunctionData({abi: ABI, data: bytesToHex(req.call!.data)});
    calls.push({
      to: bytesToHex(req.call!.to),
      functionName,
      args: args ?? [],
      blockNumber: req.blockNumber ? protoBigIntToBigint(req.blockNumber) : undefined,
    });
    if (functionName === 'checkUpkeep') {
      return {data: encodeCheckUpkeepResult(upkeepNeeded, REQUEST)};
    }
    const result = {getTopUp: topUp, ROUTER, forwarder: FORWARDER, CHAIN_SELECTOR}[functionName];
    if (result === undefined) throw new Error(`unmocked ${functionName}`);
    return {data: hexToBytes(encodeFunctionResult({abi: ABI, functionName, result} as never))};
  };
  return calls;
}

const handle = createExecutorHandler(NETWORK);
const run = (runtime = newTestRuntime()) => handle(runtime as never, PAYLOAD as never);

describe('sgho-top-up workflow', () => {
  test('logs the state and stops when the executor is not ready', () => {
    const evmMock = EvmMock.testInstance(CHAIN_SELECTOR);
    const calls = mockChain(evmMock, {...READY, status: STATUS.indexOf('NOT_DUE')});
    const {writes} = mockWrite(evmMock);

    const runtime = newTestRuntime();
    expect(run(runtime)).toBe('No top-up: NOT_DUE');
    expect(calls.map((c) => c.functionName)).toEqual(['getTopUp']);
    expect(writes).toEqual([]);
    const log = runtime.getLogs().find((l) => l.includes('status=NOT_DUE'));
    expect(log).toContain(`block=${FINALIZED_BLOCK}`);
    expect(log).toContain('owed=198349938 held=198111910');
    expect(log).toContain('rate=450bps buffer=48908 | gap=286936 topUp=286936');
    expect(log).toContain('maxFunding=500000 lastFunding=2025-12-05T02:00:00.000Z');
  });

  test('reads the top-up and the request at the finalized block', () => {
    const evmMock = EvmMock.testInstance(CHAIN_SELECTOR);
    const calls = mockChain(evmMock, READY);
    mockWrite(evmMock);

    run();
    const byName = Object.fromEntries(calls.map((c) => [c.functionName, c]));
    expect(byName.getTopUp.blockNumber).toBe(FINALIZED_BLOCK);
    expect(byName.checkUpkeep.blockNumber).toBe(FINALIZED_BLOCK);
    expect(byName.ROUTER.to).toBe(EXECUTOR);
    expect(byName.forwarder.to).toBe(ROUTER);
    expect(byName.CHAIN_SELECTOR.to).toBe(ROUTER);
  });

  test('estimates onReport on the router as the forwarder, then writes the report to it', () => {
    const evmMock = EvmMock.testInstance(CHAIN_SELECTOR);
    mockChain(evmMock, READY);
    const {estimates, writes} = mockWrite(evmMock);

    const runtime = newTestRuntime();
    expect(run(runtime)).toBe(`funded ${READY.amount} from A_TOKEN ${A_TOKEN}, tx=${TEST_TX_HASH}`);
    expect(estimates).toEqual([
      {
        from: FORWARDER,
        to: ROUTER,
        metadata: TEST_REPORT_METADATA,
        report: encodeRouterReport({
          routeId: keccak256(toHex('sgho-top-up')),
          chainSelector: CHAIN_SELECTOR,
          slotTimestamp: SLOT,
          payload: REQUEST,
        }),
      },
    ]);
    expect(writes).toEqual([{receiver: ROUTER}]);
    expect(
      runtime.getLogs().find((l) => l.includes('funded 286936 GHO from A_TOKEN')),
    ).toBeDefined();
  });

  test('does not write when the executor no longer needs a top-up', () => {
    const evmMock = EvmMock.testInstance(CHAIN_SELECTOR);
    mockChain(evmMock, READY, false);
    const {writes} = mockWrite(evmMock);

    expect(run()).toBe('No top-up');
    expect(writes).toEqual([]);
  });

  test('throws ESTIMATE_REVERTED without writing when the onReport estimate reverts', () => {
    const evmMock = EvmMock.testInstance(CHAIN_SELECTOR);
    mockChain(evmMock, READY);
    const {writes} = mockWrite(evmMock);
    evmMock.estimateGas = () => {
      throw new Error('InvalidWorkflow');
    };

    expect(robotErrorOf(run).code).toBe('ESTIMATE_REVERTED');
    expect(writes).toEqual([]);
  });

  test('stops when the trigger has no cron slot', () => {
    const evmMock = EvmMock.testInstance(CHAIN_SELECTOR);
    const calls = mockChain(evmMock, READY);

    expect(handle(newTestRuntime() as never, {} as never)).toBe('No cron slot');
    expect(calls).toEqual([]);
  });
});

describe('config', () => {
  test('runs every six hours on Ethereum', () => {
    const config = configSchema.parse(productionConfig);
    expect(config.schedule).toBe('0 0 */6 * * *');
    expect(config.evms.map((n) => n.chainName)).toEqual([CHAIN_NAME]);
  });

  test('registers a trigger only once the executor is set', () => {
    const config = configSchema.parse(productionConfig);
    expect(initWorkflow(config).length).toBe(0);
    expect(initWorkflow({...config, evms: [NETWORK]}).length).toBe(1);
  });
});
