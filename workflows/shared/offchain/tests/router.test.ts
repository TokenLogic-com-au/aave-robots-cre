import {describe, expect} from 'bun:test';
import {TxStatus} from '@chainlink/cre-sdk';
import {EvmMock, newTestRuntime, test} from '@chainlink/cre-sdk/test';
import {
  bytesToHex,
  decodeAbiParameters,
  decodeFunctionData,
  encodeFunctionResult,
  hexToBytes,
  keccak256,
  parseAbi,
  parseAbiParameters,
  toHex,
  type Hex,
} from 'viem';

import {IAaveCREReceiverABI} from '../abi/IAaveCREReceiver';
import {getEvmClient} from '../network';
import {cronSlot, encodeRouterReport, routeIdOf, submitRoutedReport} from '../router';
import {chainSelectorOf} from '../testing/mocks';

const CHAIN_NAME = 'ethereum-mainnet';
const CHAIN_SELECTOR = chainSelectorOf(CHAIN_NAME);
const EXECUTOR = '0x1111111111111111111111111111111111111111' as Hex;
const ROUTER = '0x2222222222222222222222222222222222222222' as Hex;
const FORWARDER = '0x3333333333333333333333333333333333333333' as Hex;
const TX_HASH = ('0xab' + 'cd'.repeat(31)) as Hex;
const ROUTE_ID = routeIdOf('test-job');
const SLOT = 1_765_000_000n;
const PAYLOAD = '0xbeef' as Hex;
const LABEL = 'test';

const ABI = parseAbi([
  'function ROUTER() view returns (address)',
  'function FORWARDER() view returns (address)',
  'function CHAIN_SELECTOR() view returns (uint64)',
]);
const ROUTER_REPORT = parseAbiParameters('bytes32, uint64, uint40, bytes');

function evmClient() {
  return getEvmClient({chainName: CHAIN_NAME})!;
}

/// Answers the executor's `ROUTER` and the router's `FORWARDER` and `CHAIN_SELECTOR`, and
/// records which contract each was asked of.
function mockReads(evmMock: EvmMock): Record<string, Hex> {
  const askedOf: Record<string, Hex> = {};
  evmMock.callContract = (req) => {
    const {functionName} = decodeFunctionData({abi: ABI, data: bytesToHex(req.call!.data)});
    askedOf[functionName] = bytesToHex(req.call!.to);
    const result = {ROUTER, FORWARDER, CHAIN_SELECTOR}[functionName];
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
  test('returns the scheduled execution time in seconds', () => {
    expect(cronSlot({scheduledExecutionTime: {seconds: SLOT, nanos: 0}} as never)).toBe(SLOT);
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
    let estimate: {from: Hex; to: Hex; report: Hex} | undefined;
    evmMock.estimateGas = (req) => {
      const {args} = decodeFunctionData({
        abi: IAaveCREReceiverABI,
        data: bytesToHex(req.msg!.data),
      });
      estimate = {
        from: bytesToHex(req.msg!.from),
        to: bytesToHex(req.msg!.to),
        report: args![1] as Hex,
      };
      return {gas: 400_000n};
    };
    let receiver: Hex | undefined;
    evmMock.writeReport = (input) => {
      receiver = bytesToHex(input.receiver!);
      return {txStatus: TxStatus.SUCCESS, txHash: hexToBytes(TX_HASH)};
    };

    expect(submitRoutedReport(newTestRuntime(), evmClient(), route, LABEL)).toBe(TX_HASH);
    expect(askedOf).toEqual({ROUTER: EXECUTOR, FORWARDER: ROUTER, CHAIN_SELECTOR: ROUTER});
    expect(estimate).toEqual({
      from: FORWARDER,
      to: ROUTER,
      report: encodeRouterReport({
        routeId: ROUTE_ID,
        chainSelector: CHAIN_SELECTOR,
        slotTimestamp: SLOT,
        payload: PAYLOAD,
      }),
    });
    expect(receiver).toBe(ROUTER);
  });

  test('writes nothing when the router would reject the report', () => {
    const evmMock = EvmMock.testInstance(CHAIN_SELECTOR);
    mockReads(evmMock);
    evmMock.estimateGas = () => {
      throw new Error('execution reverted');
    };
    let written = false;
    evmMock.writeReport = () => {
      written = true;
      return {txStatus: TxStatus.SUCCESS, txHash: hexToBytes(TX_HASH)};
    };

    expect(submitRoutedReport(newTestRuntime(), evmClient(), route, LABEL)).toBeNull();
    expect(written).toBe(false);
  });
});
