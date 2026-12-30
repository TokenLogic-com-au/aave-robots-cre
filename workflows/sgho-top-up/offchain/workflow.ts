import type {CronPayload, Runtime} from '@chainlink/cre-sdk';
import {formatUnits} from 'viem';

import {ISGhoTopUpExecutorABI} from '../../shared/offchain/abi/ISGhoTopUpExecutor';
import {shouldSubmit, type EvmClient} from '../../shared/offchain/checkUpkeep';
import {type Config, configSchema} from '../../shared/offchain/config';
import {EMPTY_CHECK_DATA} from '../../shared/offchain/constants';
import {finalizedBlock, read} from '../../shared/offchain/evm';
import {
  createNetworkHandler,
  initCronWorkflow,
  type DeployedNetwork,
} from '../../shared/offchain/network';
import {cronSlot, routeIdOf, submitRoutedReport} from '../../shared/offchain/router';

export {configSchema};

type ActiveNetwork = DeployedNetwork<Config['evms'][number]>;

// `ISGhoTopUpExecutor.Status` and `FundingType`, in declaration order.
export const STATUS = [
  'READY',
  'PAUSED',
  'NO_GAP',
  'FUNDING_DISABLED',
  'FUNDING_DELAY',
  'NOT_DUE',
  'INSUFFICIENT_FUNDS',
] as const;
const FUNDING_TYPE = ['GHO', 'A_TOKEN', 'VAULT'] as const;

// One name for the job: the workflow, the router route and the executor.
export const ROUTE_ID = routeIdOf('sgho-top-up');

const GHO_DECIMALS = 18;

const gho = (amount: bigint) => formatUnits(amount, GHO_DECIMALS);
const time = (timestamp: bigint) =>
  timestamp === 0n ? 'never' : new Date(Number(timestamp) * 1000).toISOString();

// Reads and decides at one finalized block; the executor checks the gap again at execution.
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
  const topUp = read(runtime, evmClient, {
    abi: ISGhoTopUpExecutorABI,
    address: executor,
    functionName: 'getTopUp',
    blockNumber,
  });
  const status = STATUS[topUp.status];
  runtime.log(
    `[${label}] block=${blockNumber} status=${status}` +
      ` | owed=${gho(topUp.totalAssets)} held=${gho(topUp.ghoBalance)}` +
      ` | rate=${topUp.targetRate}bps buffer=${gho(topUp.buffer)}` +
      ` | gap=${gho(topUp.gap)} topUp=${gho(topUp.amount)}` +
      ` | maxFunding=${gho(topUp.maxFundingAmount)} lastFunding=${time(topUp.lastFundingTimestamp)}`,
  );
  if (status !== 'READY') return `No top-up: ${status}`;

  const request = shouldSubmit(runtime, evmClient, executor, EMPTY_CHECK_DATA, label, blockNumber);
  if (!request) return 'No top-up';

  const txHash = submitRoutedReport(
    runtime,
    evmClient,
    {executor, routeId: ROUTE_ID, slotTimestamp: slot, payload: request},
    label,
  );
  const source = `${FUNDING_TYPE[topUp.fundingType]} ${topUp.fundingAddress}`;
  runtime.log(`[${label}] funded ${gho(topUp.amount)} GHO from ${source} | tx=${txHash}`);
  return `funded ${topUp.amount} from ${source}, tx=${txHash}`;
}

export const createExecutorHandler = (network: ActiveNetwork) => {
  const label = `${network.chainName}:${network.receiver}`;
  return createNetworkHandler<Config, CronPayload>(network, label, (runtime, evmClient, payload) =>
    runForNetwork(runtime, evmClient, network, label, payload),
  );
};

export const initWorkflow = (config: Config) => initCronWorkflow(config, createExecutorHandler);
