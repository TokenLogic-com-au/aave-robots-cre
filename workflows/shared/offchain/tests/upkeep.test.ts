import {describe, expect} from 'bun:test';
import {TxStatus, type ProtoBigInt} from '@chainlink/cre-sdk';
import {EvmMock, newTestRuntime, test} from '@chainlink/cre-sdk/test';
import {zeroAddress, type Hex} from 'viem';

import {
  chainSelectorOf,
  checkUpkeepMock,
  mockWrite,
  TEST_TX_HASH,
  type CallContractInput,
} from '../testing/mocks';
import type {NetworkConfig} from '../config';
import {createUpkeepWorkflow} from '../upkeep';

const CHAIN_NAME = 'ethereum-mainnet';
const CHAIN_SELECTOR = chainSelectorOf(CHAIN_NAME);
const RECEIVER = '0x1111111111111111111111111111111111111111' as Hex;
const FORWARDER = '0x2222222222222222222222222222222222222222' as Hex;
// The workflow treats performData as opaque (it only signs it), so any non-empty payload works.
const PERFORM_DATA = '0xdeadbeef' as Hex;
const SCHEDULE = '0 */10 * * * *';
const NETWORK: NetworkConfig = {chainName: CHAIN_NAME, isTestnet: false, receiver: RECEIVER};

const workflow = createUpkeepWorkflow({idle: 'No action needed', done: 'actions performed'});
const run = (network = NETWORK, {createReceiverHandler} = workflow) =>
  createReceiverHandler(network)(newTestRuntime() as never);

describe('createUpkeepWorkflow', () => {
  test('exports the shared config schema', () => {
    const config = workflow.configSchema.parse({schedule: SCHEDULE, evms: [NETWORK]});
    expect(config.evms[0].receiver).toBe(RECEIVER);
  });

  test('calls checkUpkeep with empty checkData and returns `idle` when no upkeep is needed', () => {
    const evmMock = EvmMock.testInstance(CHAIN_SELECTOR);
    let checkData: Hex | undefined;
    evmMock.callContract = checkUpkeepMock(false, '0x', (data) => (checkData = data));
    const {writes} = mockWrite(evmMock);

    expect(run()).toBe('No action needed');
    expect(checkData).toBe('0x');
    expect(writes).toEqual([]);
  });

  test('calls checkUpkeep at the latest block, or at the last finalized one when configured', () => {
    const blockNumbers: (ProtoBigInt | undefined)[] = [];
    EvmMock.testInstance(CHAIN_SELECTOR).callContract = (
      req: CallContractInput & {blockNumber?: ProtoBigInt},
    ) => {
      blockNumbers.push(req.blockNumber);
      return checkUpkeepMock(false, '0x')(req);
    };

    run();
    run(NETWORK, createUpkeepWorkflow({idle: 'idle', done: 'done', finalized: true}));

    expect(blockNumbers[0]).toBeUndefined();
    // The SDK tags the last finalized block as -3.
    expect(blockNumbers[1]!.sign).toBe(-1n);
    expect(blockNumbers[1]!.absVal).toEqual(Uint8Array.of(3));
  });

  test('calls checkUpkeep with the configured checkData', () => {
    let checkData: Hex | undefined;
    EvmMock.testInstance(CHAIN_SELECTOR).callContract = checkUpkeepMock(
      false,
      '0x',
      (data) => (checkData = data),
    );

    run(NETWORK, createUpkeepWorkflow({idle: 'idle', done: 'done', checkData: '0x1234'}));
    expect(checkData).toBe('0x1234');
  });

  test('throws when checkUpkeep reverts', () => {
    EvmMock.testInstance(CHAIN_SELECTOR).callContract = () => {
      throw new Error('checkUpkeep reverted');
    };

    expect(() => run()).toThrow('checkUpkeep call failed');
  });

  test('estimates and writes the performData to the receiver and returns `done` with the tx', () => {
    const evmMock = EvmMock.testInstance(CHAIN_SELECTOR);
    evmMock.callContract = checkUpkeepMock(true, PERFORM_DATA);
    const {estimates, writes} = mockWrite(evmMock);

    expect(run()).toBe(`actions performed, tx=${TEST_TX_HASH}`);
    expect(estimates.map(({to, report}) => ({to, report}))).toEqual([
      {to: RECEIVER, report: PERFORM_DATA},
    ]);
    expect(writes).toEqual([{receiver: RECEIVER}]);
  });

  test('estimates as the zero address when the network sets no forwarder', () => {
    const evmMock = EvmMock.testInstance(CHAIN_SELECTOR);
    evmMock.callContract = checkUpkeepMock(true, PERFORM_DATA);
    const {estimates} = mockWrite(evmMock);

    run();
    expect(estimates.map(({from}) => from)).toEqual([zeroAddress]);
  });

  test('estimates as the forwarder when the network sets one', () => {
    const evmMock = EvmMock.testInstance(CHAIN_SELECTOR);
    evmMock.callContract = checkUpkeepMock(true, PERFORM_DATA);
    const {estimates, writes} = mockWrite(evmMock);

    expect(run({...NETWORK, forwarder: FORWARDER})).toBe(`actions performed, tx=${TEST_TX_HASH}`);
    expect(estimates.map(({from}) => from)).toEqual([FORWARDER]);
    expect(writes).toEqual([{receiver: RECEIVER}]);
  });

  test('throws without writing when onReport would revert', () => {
    const evmMock = EvmMock.testInstance(CHAIN_SELECTOR);
    evmMock.callContract = checkUpkeepMock(true, PERFORM_DATA);
    const {writes} = mockWrite(evmMock);
    evmMock.estimateGas = () => {
      throw new Error('NoActionCanBePerformed');
    };

    expect(() => run()).toThrow('onReport estimate failed');
    expect(writes).toEqual([]);
  });

  test('throws when the write fails', () => {
    const evmMock = EvmMock.testInstance(CHAIN_SELECTOR);
    evmMock.callContract = checkUpkeepMock(true, PERFORM_DATA);
    mockWrite(evmMock);
    evmMock.writeReport = () => ({txStatus: TxStatus.REVERTED, errorMessage: 'reverted'});

    expect(() => run()).toThrow('err=reverted');
  });

  test('throws for an unknown chain', () => {
    expect(() => run({...NETWORK, chainName: 'made-up-chain'})).toThrow(
      'network made-up-chain not found',
    );
  });
});

describe('createUpkeepWorkflow initWorkflow', () => {
  test('registers one cron handler per network with a receiver, on the config schedule', () => {
    const handlers = workflow.initWorkflow({
      schedule: SCHEDULE,
      evms: [
        NETWORK,
        {...NETWORK, chainName: 'polygon-mainnet'},
        {...NETWORK, chainName: 'avalanche-mainnet', receiver: ''},
      ],
    });
    expect(handlers).toHaveLength(2);
    expect(handlers[0].trigger.config.schedule).toBe(SCHEDULE);
  });
});
