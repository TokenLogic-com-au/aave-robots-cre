import {describe, expect} from 'bun:test';
import {bigintToProtoBigInt, protoBigIntToBigint} from '@chainlink/cre-sdk';
import {EvmMock, newTestRuntime, test} from '@chainlink/cre-sdk/test';
import {
  bytesToHex,
  decodeFunctionData,
  encodeFunctionResult,
  hexToBytes,
  parseAbi,
  parseUnits,
  zeroAddress,
  type Hex,
} from 'viem';

import {ISGhoTopUpExecutorABI} from '../../shared/offchain/abi/ISGhoTopUpExecutor';
import {encodeRouterReport} from '../../shared/offchain/router';
import {
  chainSelectorOf,
  mockWrite,
  robotErrorOf,
  TEST_REPORT_METADATA,
  TEST_TX_HASH,
} from '../../shared/offchain/testing/mocks';
import {configSchema, createExecutorHandler, initWorkflow, ROUTE_ID} from './workflow';
import productionConfig from './config.production.json';

const CHAIN_NAME = 'ethereum-mainnet';
const CHAIN_SELECTOR = chainSelectorOf(CHAIN_NAME);
const EXECUTOR = '0x1111111111111111111111111111111111111111' as Hex;
const ROUTER = '0x2222222222222222222222222222222222222222' as Hex;
const FORWARDER = '0x3333333333333333333333333333333333333333' as Hex;
const A_TOKEN = '0x18eFE565A5373f430e2F809b97De30335B3ad96A' as Hex;
const FINALIZED_BLOCK = 26_640_000n;
const SLOT = 1_765_000_000n;
const PAYLOAD = {scheduledExecutionTime: {seconds: SLOT, nanos: 0}};
const NETWORK = {chainName: CHAIN_NAME, isTestnet: false, receiver: EXECUTOR};

// Every view the workflow calls, on the executor and on the router.
const ABI = [
  ...ISGhoTopUpExecutorABI,
  ...parseAbi([
    'function ROUTER() view returns (address)',
    'function forwarder() view returns (address)',
    'function CHAIN_SELECTOR() view returns (uint64)',
  ]),
];

// `getTopUp()`: amount, funding type (1 is the aToken) and source.
type TopUp = readonly [bigint, number, Hex];
const AMOUNT = parseUnits('286936', 18);
const DUE: TopUp = [AMOUNT, 1, A_TOKEN];
const NOT_DUE: TopUp = [0n, 0, zeroAddress];
const UNFUNDED: TopUp = [AMOUNT, 0, zeroAddress];

type Call = {to: Hex; functionName: string; blockNumber?: bigint};

function mockChain(evmMock: EvmMock, topUp: TopUp): Call[] {
  const calls: Call[] = [];
  evmMock.headerByNumber = (req) => {
    expect(protoBigIntToBigint(req.blockNumber!)).toBe(-3n);
    return {header: {blockNumber: bigintToProtoBigInt(FINALIZED_BLOCK)}};
  };
  evmMock.callContract = (req) => {
    const {functionName} = decodeFunctionData({abi: ABI, data: bytesToHex(req.call!.data)});
    calls.push({
      to: bytesToHex(req.call!.to),
      functionName,
      blockNumber: req.blockNumber ? protoBigIntToBigint(req.blockNumber) : undefined,
    });
    const result = {getTopUp: topUp, ROUTER, forwarder: FORWARDER, CHAIN_SELECTOR}[functionName];
    if (result === undefined) throw new Error(`unmocked ${functionName}`);
    return {data: hexToBytes(encodeFunctionResult({abi: ABI, functionName, result} as never))};
  };
  return calls;
}

const handle = createExecutorHandler(NETWORK);
const run = (runtime = newTestRuntime()) => handle(runtime as never, PAYLOAD as never);

describe('sgho-top-up workflow', () => {
  test('logs the top-up and stops when none is due', () => {
    const evmMock = EvmMock.testInstance(CHAIN_SELECTOR);
    const calls = mockChain(evmMock, NOT_DUE);
    const {writes} = mockWrite(evmMock);

    const runtime = newTestRuntime();
    expect(run(runtime)).toBe('No top-up due');
    expect(calls.map((c) => c.functionName)).toEqual(['getTopUp']);
    expect(writes).toEqual([]);
    expect(
      runtime.getLogs().find((l) => l.includes(`block=${FINALIZED_BLOCK} topUp=0`)),
    ).toBeDefined();
  });

  test('fails the run without writing when no Collector source covers the top-up', () => {
    const evmMock = EvmMock.testInstance(CHAIN_SELECTOR);
    mockChain(evmMock, UNFUNDED);
    const {writes} = mockWrite(evmMock);

    expect(() => run()).toThrow('no Collector source covers a top-up of 286936 GHO');
    expect(writes).toEqual([]);
  });

  test('reads the top-up at the finalized block', () => {
    const evmMock = EvmMock.testInstance(CHAIN_SELECTOR);
    const calls = mockChain(evmMock, DUE);
    mockWrite(evmMock);

    run();
    const byName = Object.fromEntries(calls.map((c) => [c.functionName, c]));
    expect(byName.getTopUp.to).toBe(EXECUTOR);
    expect(byName.getTopUp.blockNumber).toBe(FINALIZED_BLOCK);
    expect(byName.ROUTER.to).toBe(EXECUTOR);
    expect(byName.forwarder.to).toBe(ROUTER);
    expect(byName.CHAIN_SELECTOR.to).toBe(ROUTER);
  });

  test('estimates onReport on the router as the forwarder, then writes an empty payload to it', () => {
    const evmMock = EvmMock.testInstance(CHAIN_SELECTOR);
    mockChain(evmMock, DUE);
    const {estimates, writes} = mockWrite(evmMock);

    const runtime = newTestRuntime();
    expect(run(runtime)).toBe(`funded about ${AMOUNT} from ${A_TOKEN}, tx=${TEST_TX_HASH}`);
    expect(estimates).toEqual([
      {
        from: FORWARDER,
        to: ROUTER,
        metadata: TEST_REPORT_METADATA,
        report: encodeRouterReport({
          routeId: ROUTE_ID,
          chainSelector: CHAIN_SELECTOR,
          slotTimestamp: SLOT,
          payload: '0x',
        }),
      },
    ]);
    expect(writes).toEqual([{receiver: ROUTER}]);
    expect(
      runtime.getLogs().find((l) => l.includes(`funded about 286936 GHO from ${A_TOKEN}`)),
    ).toBeDefined();
  });

  test('throws ESTIMATE_REVERTED without writing when the onReport estimate reverts', () => {
    const evmMock = EvmMock.testInstance(CHAIN_SELECTOR);
    mockChain(evmMock, DUE);
    const {writes} = mockWrite(evmMock);
    evmMock.estimateGas = () => {
      throw new Error('InvalidWorkflow');
    };

    expect(robotErrorOf(run).code).toBe('ESTIMATE_REVERTED');
    expect(writes).toEqual([]);
  });

  test('stops when the trigger has no cron slot', () => {
    const evmMock = EvmMock.testInstance(CHAIN_SELECTOR);
    const calls = mockChain(evmMock, DUE);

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
