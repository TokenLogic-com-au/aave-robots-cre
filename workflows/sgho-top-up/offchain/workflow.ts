import type {CronPayload, Runtime} from '@chainlink/cre-sdk';
import {erc20Abi, formatUnits, zeroAddress, type Hex} from 'viem';

import {ISGhoTopUpExecutorABI} from '../../shared/offchain/abi/ISGhoTopUpExecutor';
import {IsGhoABI} from '../../shared/offchain/abi/IsGho';
import {IsGhoStewardABI} from '../../shared/offchain/abi/IsGhoSteward';
import type {EvmClient} from '../../shared/offchain/checkUpkeep';
import {type Config, configSchema} from '../../shared/offchain/config';
import {finalizedBlock, read} from '../../shared/offchain/evm';
import {
  createNetworkHandler,
  initCronWorkflow,
  type DeployedNetwork,
} from '../../shared/offchain/network';
import {cronSlot, routeIdOf, submitRoutedReport} from '../../shared/offchain/router';

export {configSchema};

type ActiveNetwork = DeployedNetwork<Config['evms'][number]>;

// One name for the job: the workflow, the router route and the executor.
export const ROUTE_ID = routeIdOf('sgho-top-up');

// The executor computes the top-up itself at execution and ignores the payload of the report.
const EMPTY_PAYLOAD = '0x';

const GHO_DECIMALS = 18;

const gho = (amount: bigint) => formatUnits(amount, GHO_DECIMALS);

// `getTopUp` returns zero for several reasons: this shows the ones that need a human, a paused sGHO
// or a zero steward maximum.
function describeState(
  runtime: Runtime<Config>,
  evmClient: EvmClient,
  executor: Hex,
  blockNumber: bigint,
): string {
  const addressOf = (functionName: 'SGHO' | 'GHO' | 'STEWARD') =>
    read(runtime, evmClient, {
      abi: ISGhoTopUpExecutorABI,
      address: executor,
      functionName,
      blockNumber,
    });
  const sGho = addressOf('SGHO');
  const paused = read(runtime, evmClient, {
    abi: IsGhoABI,
    address: sGho,
    functionName: 'paused',
    blockNumber,
  });
  const owed = read(runtime, evmClient, {
    abi: IsGhoABI,
    address: sGho,
    functionName: 'totalAssets',
    blockNumber,
  });
  const held = read(runtime, evmClient, {
    abi: erc20Abi,
    address: addressOf('GHO'),
    functionName: 'balanceOf',
    args: [sGho],
    blockNumber,
  });
  const maxFunding = read(runtime, evmClient, {
    abi: IsGhoStewardABI,
    address: addressOf('STEWARD'),
    functionName: 'getMaxFundingAmount',
    blockNumber,
  });
  return `paused=${paused} owed=${gho(owed)} held=${gho(held)} maxFunding=${gho(maxFunding)}`;
}

// Reads the top-up at a finalized block, only to skip a tick with nothing to fund: the executor
// decides the amount and the source again when the router calls it.
export function runForNetwork(
  runtime: Runtime<Config>,
  evmClient: EvmClient,
  network: ActiveNetwork,
  label: string,
  payload?: CronPayload,
): string {
  const slot = cronSlot(payload);
  if (slot === undefined) {
    runtime.log(`[${label}] trigger has no cron slot — skipping`);
    return 'No cron slot';
  }

  const executor = network.receiver;
  const blockNumber = finalizedBlock(runtime, evmClient);
  const [amount, , source] = read(runtime, evmClient, {
    abi: ISGhoTopUpExecutorABI,
    address: executor,
    functionName: 'getTopUp',
    blockNumber,
  });
  runtime.log(`[${label}] block=${blockNumber} topUp=${gho(amount)} source=${source}`);
  if (amount === 0n) {
    runtime.log(`[${label}] ${describeState(runtime, evmClient, executor, blockNumber)}`);
    return 'No top-up due';
  }
  // A top-up is due and the Collector cannot pay it: fail the run so that it is noticed.
  if (source === zeroAddress) {
    throw new Error(`[${label}] no Collector source covers a top-up of ${gho(amount)} GHO`);
  }

  const txHash = submitRoutedReport(
    runtime,
    evmClient,
    {executor, routeId: ROUTE_ID, slotTimestamp: slot, payload: EMPTY_PAYLOAD},
    label,
  );
  runtime.log(`[${label}] funded about ${gho(amount)} GHO from ${source} | tx=${txHash}`);
  return `funded about ${amount} from ${source}, tx=${txHash}`;
}

export const createExecutorHandler = (network: ActiveNetwork) => {
  const label = `${network.chainName}:${network.receiver}`;
  return createNetworkHandler<Config, CronPayload>(network, label, (runtime, evmClient, payload) =>
    runForNetwork(runtime, evmClient, network, label, payload),
  );
};

export const initWorkflow = (config: Config) => initCronWorkflow(config, createExecutorHandler);
