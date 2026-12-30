import {describe, expect} from 'bun:test';
import {bigintToProtoBigInt, protoBigIntToBigint} from '@chainlink/cre-sdk';
import {EvmMock, newTestRuntime, test} from '@chainlink/cre-sdk/test';
import {bytesToHex, decodeFunctionData, encodeFunctionResult, hexToBytes, parseAbi} from 'viem';

import {finalizedBlock, read} from '../evm';
import {chainSelectorOf, testEvmClient} from '../testing/mocks';

const CHAIN_NAME = 'ethereum-mainnet';
const CHAIN_SELECTOR = chainSelectorOf(CHAIN_NAME);
const TOKEN = '0x1111111111111111111111111111111111111111';
const HOLDER = '0x2222222222222222222222222222222222222222';
const ABI = parseAbi([
  'function totalSupply() view returns (uint256)',
  'function balanceOf(address) view returns (uint256)',
]);

const evmClient = () => testEvmClient(CHAIN_NAME);

describe('read', () => {
  test('calls a function without args at the latest block', () => {
    const evmMock = EvmMock.testInstance(CHAIN_SELECTOR);
    evmMock.callContract = (req) => {
      expect(bytesToHex(req.call!.to)).toBe(TOKEN);
      expect(req.blockNumber).toBeUndefined();
      const {functionName} = decodeFunctionData({abi: ABI, data: bytesToHex(req.call!.data)});
      expect(functionName).toBe('totalSupply');
      return {
        data: hexToBytes(encodeFunctionResult({abi: ABI, functionName: 'totalSupply', result: 7n})),
      };
    };

    const supply = read(newTestRuntime(), evmClient(), {
      abi: ABI,
      address: TOKEN,
      functionName: 'totalSupply',
    });
    expect(supply).toBe(7n);
  });

  test('passes args and the block number', () => {
    const evmMock = EvmMock.testInstance(CHAIN_SELECTOR);
    evmMock.callContract = (req) => {
      expect(protoBigIntToBigint(req.blockNumber!)).toBe(123n);
      const {functionName, args} = decodeFunctionData({
        abi: ABI,
        data: bytesToHex(req.call!.data),
      });
      expect(functionName).toBe('balanceOf');
      expect(args).toEqual([HOLDER]);
      return {
        data: hexToBytes(encodeFunctionResult({abi: ABI, functionName: 'balanceOf', result: 42n})),
      };
    };

    const balance = read(newTestRuntime(), evmClient(), {
      abi: ABI,
      address: TOKEN,
      functionName: 'balanceOf',
      args: [HOLDER],
      blockNumber: 123n,
    });
    expect(balance).toBe(42n);
  });

  test('reads at the last finalized block when asked', () => {
    const evmMock = EvmMock.testInstance(CHAIN_SELECTOR);
    evmMock.callContract = (req) => {
      // The SDK tags the last finalized block as -3.
      expect(protoBigIntToBigint(req.blockNumber!)).toBe(-3n);
      return {
        data: hexToBytes(encodeFunctionResult({abi: ABI, functionName: 'balanceOf', result: 42n})),
      };
    };

    const balance = read(newTestRuntime(), evmClient(), {
      abi: ABI,
      address: TOKEN,
      functionName: 'balanceOf',
      args: [HOLDER],
      blockNumber: 'finalized',
    });
    expect(balance).toBe(42n);
  });
});

describe('finalizedBlock', () => {
  test('returns the number of the last finalized block', () => {
    const evmMock = EvmMock.testInstance(CHAIN_SELECTOR);
    evmMock.headerByNumber = (req) => {
      expect(protoBigIntToBigint(req.blockNumber!)).toBe(-3n);
      return {header: {blockNumber: bigintToProtoBigInt(26_640_000n)}};
    };

    expect(finalizedBlock(newTestRuntime(), evmClient())).toBe(26_640_000n);
  });

  test('throws when the header is missing', () => {
    EvmMock.testInstance(CHAIN_SELECTOR).headerByNumber = () => ({});

    expect(() => finalizedBlock(newTestRuntime(), evmClient())).toThrow(
      'no finalized block header',
    );
  });
});
