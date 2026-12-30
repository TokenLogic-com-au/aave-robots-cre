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

// The yield sGHO owes over a number of days, rounded down like in the executor.
const yieldOver = (owed: bigint, targetRate: number, days: bigint) =>
  (owed * BigInt(targetRate) * days) / (10_000n * 365n);

// `getTopUp` returns zero for several reasons. A paused sGHO or a zero steward maximum stop every
// top-up until someone acts, so they fail the run. A low reserve or a low maximum only warn.
function checkState(
  runtime: Runtime<Config>,
  evmClient: EvmClient,
  executor: Hex,
  blockNumber: bigint,
  label: string,
): void {
  const executorAt = {abi: ISGhoTopUpExecutorABI, address: executor, blockNumber} as const;
  const sGho = read(runtime, evmClient, {...executorAt, functionName: 'SGHO'});
  const sGhoAt = {abi: IsGhoABI, address: sGho, blockNumber} as const;

  const paused = read(runtime, evmClient, {...sGhoAt, functionName: 'paused'});
  const owed = read(runtime, evmClient, {...sGhoAt, functionName: 'totalAssets'});
  const targetRate = read(runtime, evmClient, {...sGhoAt, functionName: 'targetRate'});
  const held = read(runtime, evmClient, {
    abi: erc20Abi,
    address: read(runtime, evmClient, {...executorAt, functionName: 'GHO'}),
    functionName: 'balanceOf',
    args: [sGho],
    blockNumber,
  });
  const maxFunding = read(runtime, evmClient, {
    abi: IsGhoStewardABI,
    address: read(runtime, evmClient, {...executorAt, functionName: 'STEWARD'}),
    functionName: 'getMaxFundingAmount',
    blockNumber,
  });
  runtime.log(
    `[${label}] paused=${paused} owed=${gho(owed)} held=${gho(held)} maxFunding=${gho(maxFunding)}`,
  );
  if (paused) throw new Error(`[${label}] sGHO is paused`);
  if (maxFunding === 0n) throw new Error(`[${label}] the steward maximum is zero`);

  const minBufferDays = read(runtime, evmClient, {...executorAt, functionName: 'getMinBufferDays'});
  if (held < owed + yieldOver(owed, targetRate, minBufferDays)) {
    runtime.log(
      `[${label}] WARNING: sGHO holds less than ${minBufferDays} days of yield and waits for the steward delay`,
    );
  }
  const bufferDays = read(runtime, evmClient, {...executorAt, functionName: 'getBufferDays'});
  const buffer = yieldOver(owed, targetRate, bufferDays);
  if (maxFunding < buffer) {
    runtime.log(
      `[${label}] WARNING: the steward maximum is below ${bufferDays} days of yield (${gho(buffer)} GHO)`,
    );
  }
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
    checkState(runtime, evmClient, executor, blockNumber, label);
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
