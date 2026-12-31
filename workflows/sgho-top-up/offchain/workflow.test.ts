import {describe, expect} from 'bun:test';
import {bigintToProtoBigInt, protoBigIntToBigint} from '@chainlink/cre-sdk';
import {EvmMock, newTestRuntime, test} from '@chainlink/cre-sdk/test';
import {
  bytesToHex,
  decodeFunctionData,
  encodeFunctionResult,
  erc20Abi,
  hexToBytes,
  parseUnits,
  zeroAddress,
  type Hex,
} from 'viem';

import {IAutomationRouterABI} from '../../shared/offchain/abi/IAutomationRouter';
import {IExecutorBaseABI} from '../../shared/offchain/abi/IExecutorBase';
import {ISGhoTopUpExecutorABI} from '../../shared/offchain/abi/ISGhoTopUpExecutor';
import {IsGhoABI} from '../../shared/offchain/abi/IsGho';
import {IsGhoStewardABI} from '../../shared/offchain/abi/IsGhoSteward';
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
const STEWARD = '0x4444444444444444444444444444444444444444' as Hex;
const SGHO = '0x5555555555555555555555555555555555555555' as Hex;
const GHO = '0x6666666666666666666666666666666666666666' as Hex;
const FINALIZED_BLOCK = 26_640_000n;
const SLOT = 1_765_000_000n;
const PAYLOAD = {scheduledExecutionTime: {seconds: SLOT, nanos: 0}};
const NETWORK = {chainName: CHAIN_NAME, isTestnet: false, receiver: EXECUTOR};

// Every view the workflow calls.
const ABI = [
  ...ISGhoTopUpExecutorABI,
  ...IExecutorBaseABI,
  ...IAutomationRouterABI,
  ...IsGhoABI,
  ...IsGhoStewardABI,
  ...erc20Abi,
];

// `getTopUp()`: amount and source.
type TopUp = readonly [bigint, Hex];
const AMOUNT = parseUnits('286936', 18);
const DUE: TopUp = [AMOUNT, A_TOKEN];
const NOT_DUE: TopUp = [0n, zeroAddress];
const UNFUNDED: TopUp = [AMOUNT, zeroAddress];

// 198M GHO owed at 4.41%: two days of yield are about 47,930 GHO and seven about 167,755.
const OWED = parseUnits('198349938', 18);
const HEALTHY = {
  paused: false,
  totalAssets: OWED,
  targetRate: 441,
  balanceOf: OWED + parseUnits('100000', 18),
  getMaxFundingAmount: parseUnits('200000', 18),
};

type Call = {to: Hex; functionName: string; blockNumber?: bigint};

function mockChain(evmMock: EvmMock, topUp: TopUp, state: Partial<typeof HEALTHY> = {}): Call[] {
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
    const results: Record<string, unknown> = {
      getTopUp: topUp,
      ROUTER,
      forwarder: FORWARDER,
      CHAIN_SELECTOR,
      STEWARD,
      SGHO,
      GHO,
      getBufferDays: 7n,
      getMinBufferDays: 2n,
      ...HEALTHY,
      ...state,
    };
    const result = results[functionName];
    if (result === undefined) throw new Error(`unmocked ${functionName}`);
    return {data: hexToBytes(encodeFunctionResult({abi: ABI, functionName, result} as never))};
  };
  return calls;
}

const handle = createExecutorHandler(NETWORK);
const run = (runtime = newTestRuntime()) => handle(runtime as never, PAYLOAD as never);

describe('sgho-top-up workflow', () => {
  test('logs the state of sGHO and stops when no top-up is due', () => {
    const evmMock = EvmMock.testInstance(CHAIN_SELECTOR);
    const calls = mockChain(evmMock, NOT_DUE);
    const {writes} = mockWrite(evmMock);

    const runtime = newTestRuntime();
    expect(run(runtime)).toBe('No top-up due');
    expect(writes).toEqual([]);
    expect(calls.every((c) => c.blockNumber === FINALIZED_BLOCK)).toBe(true);
    const byName = Object.fromEntries(calls.map((c) => [c.functionName, c]));
    expect(byName.paused.to).toBe(SGHO);
    expect(byName.totalAssets.to).toBe(SGHO);
    expect(byName.targetRate.to).toBe(SGHO);
    expect(byName.balanceOf.to).toBe(GHO);
    expect(byName.getMaxFundingAmount.to).toBe(STEWARD);
    const logs = runtime.getLogs().join();
    expect(logs).toContain(`block=${FINALIZED_BLOCK} topUp=0`);
    expect(logs).toContain('paused=false owed=198349938 held=198449938 maxFunding=200000');
    expect(logs).not.toContain('WARNING');
    // CRE allows 15 reads per execution, counting the header.
    expect(calls.length + 1).toBeLessThanOrEqual(15);
  });

  test('fails the run when sGHO is paused', () => {
    const evmMock = EvmMock.testInstance(CHAIN_SELECTOR);
    mockChain(evmMock, NOT_DUE, {paused: true});
    const {writes} = mockWrite(evmMock);

    const runtime = newTestRuntime();
    expect(() => run(runtime)).toThrow('sGHO is paused');
    expect(runtime.getLogs().join()).toContain('paused=true');
    expect(writes).toEqual([]);
  });

  test('fails the run when the steward maximum is zero', () => {
    const evmMock = EvmMock.testInstance(CHAIN_SELECTOR);
    mockChain(evmMock, NOT_DUE, {getMaxFundingAmount: 0n});
    const {writes} = mockWrite(evmMock);

    expect(() => run()).toThrow('the steward maximum is zero');
    expect(writes).toEqual([]);
  });

  test('warns when sGHO holds less than the min buffer days of yield', () => {
    const minBuffer = (OWED * 441n * 2n) / 3_650_000n;
    const logsWhenHolding = (balanceOf: bigint) => {
      const evmMock = EvmMock.testInstance(CHAIN_SELECTOR);
      mockChain(evmMock, NOT_DUE, {balanceOf});
      const runtime = newTestRuntime();
      expect(run(runtime)).toBe('No top-up due');
      return runtime.getLogs().join();
    };

    expect(logsWhenHolding(OWED + minBuffer - 1n)).toContain(
      'WARNING: sGHO holds less than 2 days of yield',
    );
    expect(logsWhenHolding(OWED + minBuffer)).not.toContain('WARNING');
  });

  test('warns when the steward maximum is below the buffer days of yield', () => {
    const buffer = (OWED * 441n * 7n) / 3_650_000n;
    const logsWithMaximum = (getMaxFundingAmount: bigint) => {
      const evmMock = EvmMock.testInstance(CHAIN_SELECTOR);
      mockChain(evmMock, NOT_DUE, {getMaxFundingAmount});
      const runtime = newTestRuntime();
      expect(run(runtime)).toBe('No top-up due');
      return runtime.getLogs().join();
    };

    expect(logsWithMaximum(buffer - 1n)).toContain(
      'WARNING: the steward maximum is below 7 days of yield',
    );
    expect(logsWithMaximum(buffer)).not.toContain('WARNING');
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
  test('runs every six hours on Ethereum and Arbitrum', () => {
    const config = configSchema.parse(productionConfig);
    expect(config.schedule).toBe('0 0 */6 * * *');
    expect(config.evms.map((n) => n.chainName)).toEqual([
      CHAIN_NAME,
      'ethereum-mainnet-arbitrum-1',
    ]);
  });

  test('registers a trigger only once the executor is set', () => {
    const config = configSchema.parse(productionConfig);
    expect(initWorkflow(config).length).toBe(0);
    expect(initWorkflow({...config, evms: [NETWORK]}).length).toBe(1);
    const evms = config.evms.map((n) => ({...n, receiver: EXECUTOR}));
    expect(initWorkflow({...config, evms}).length).toBe(2);
  });
});
