import {describe, expect} from 'bun:test';
import {EvmMock, newTestRuntime, test} from '@chainlink/cre-sdk/test';
import {
  bytesToHex,
  decodeAbiParameters,
  decodeFunctionData,
  encodeFunctionResult,
  hexToBytes,
  keccak256,
  parseAbiParameters,
  toHex,
  type Hex,
} from 'viem';

import {IAutomationRouterABI} from '../abi/IAutomationRouter';
import {IExecutorBaseABI} from '../abi/IExecutorBase';
import {
  cronSlot,
  encodeRouterReport,
  routeIdOf,
  SLOT_DELAY_SECONDS,
  submitRoutedReport,
} from '../router';
import {
  chainSelectorOf,
  mockWrite,
  testEvmClient,
  TEST_REPORT_METADATA,
  TEST_TX_HASH,
} from '../testing/mocks';

const CHAIN_NAME = 'ethereum-mainnet';
const CHAIN_SELECTOR = chainSelectorOf(CHAIN_NAME);
const EXECUTOR = '0x1111111111111111111111111111111111111111' as Hex;
const ROUTER = '0x2222222222222222222222222222222222222222' as Hex;
const FORWARDER = '0x3333333333333333333333333333333333333333' as Hex;
const ROUTE_ID = routeIdOf('test-job');
const SLOT = 1_765_000_000n;
const PAYLOAD = '0xbeef' as Hex;
const LABEL = 'test';

const ABI = [...IExecutorBaseABI, ...IAutomationRouterABI];
const ROUTER_REPORT = parseAbiParameters('bytes32, uint64, uint40, bytes');

const evmClient = () => testEvmClient(CHAIN_NAME);

/// Answers the executor's `ROUTER` and the router's `forwarder` and `CHAIN_SELECTOR`, and
/// records which contract each was asked of.
function mockReads(evmMock: EvmMock): Record<string, Hex> {
  const askedOf: Record<string, Hex> = {};
  evmMock.callContract = (req) => {
    const {functionName} = decodeFunctionData({abi: ABI, data: bytesToHex(req.call!.data)});
    askedOf[functionName] = bytesToHex(req.call!.to);
    const result = {ROUTER, forwarder: FORWARDER, CHAIN_SELECTOR}[functionName];
    return {data: hexToBytes(encodeFunctionResult({abi: ABI, functionName, result} as never))};
  };
  return askedOf;
}

describe('routeIdOf', () => {
  test('hashes the job name', () => {
    expect(routeIdOf('sgho-top-up')).toBe(keccak256(toHex('sgho-top-up')));
  });
});

describe('cronSlot', () => {
  test('returns the scheduled execution time in seconds, set back by the delay', () => {
    expect(cronSlot({scheduledExecutionTime: {seconds: SLOT, nanos: 0}} as never)).toBe(
      SLOT - SLOT_DELAY_SECONDS,
    );
  });

  test('returns undefined without a payload or a scheduled time', () => {
    expect(cronSlot()).toBeUndefined();
    expect(cronSlot({} as never)).toBeUndefined();
  });
});

describe('encodeRouterReport', () => {
  test('encodes the route, chain selector, slot and payload', () => {
    const report = encodeRouterReport({
      routeId: ROUTE_ID,
      chainSelector: CHAIN_SELECTOR,
      slotTimestamp: SLOT,
      payload: PAYLOAD,
    });
    expect(decodeAbiParameters(ROUTER_REPORT, report)).toEqual([
      ROUTE_ID,
      CHAIN_SELECTOR,
      Number(SLOT),
      PAYLOAD,
    ]);
  });
});

describe('submitRoutedReport', () => {
  const route = {routeId: ROUTE_ID, executor: EXECUTOR, slotTimestamp: SLOT, payload: PAYLOAD};

  test('writes the router report to the router, estimating as the forwarder', () => {
    const evmMock = EvmMock.testInstance(CHAIN_SELECTOR);
    const askedOf = mockReads(evmMock);
    const {estimates, writes} = mockWrite(evmMock);

    expect(submitRoutedReport(newTestRuntime(), evmClient(), route, LABEL)).toBe(TEST_TX_HASH);
    expect(askedOf).toEqual({ROUTER: EXECUTOR, forwarder: ROUTER, CHAIN_SELECTOR: ROUTER});
    expect(estimates).toEqual([
      {
        from: FORWARDER,
        to: ROUTER,
        metadata: TEST_REPORT_METADATA,
        report: encodeRouterReport({
          routeId: ROUTE_ID,
          chainSelector: CHAIN_SELECTOR,
          slotTimestamp: SLOT,
          payload: PAYLOAD,
        }),
      },
    ]);
    expect(writes).toEqual([{receiver: ROUTER}]);
  });

  test('throws without writing when the router would reject the report', () => {
    const evmMock = EvmMock.testInstance(CHAIN_SELECTOR);
    mockReads(evmMock);
    const {writes} = mockWrite(evmMock);
    evmMock.estimateGas = () => {
      throw new Error('execution reverted');
    };

    expect(() => submitRoutedReport(newTestRuntime(), evmClient(), route, LABEL)).toThrow(
      'onReport estimate failed',
    );
    expect(writes).toEqual([]);
  });
});
