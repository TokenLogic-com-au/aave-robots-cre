import type {CronPayload, Runtime} from '@chainlink/cre-sdk';
import {encodeAbiParameters, keccak256, parseAbiParameters, toHex, type Hex} from 'viem';

import {IAutomationRouterABI} from './abi/IAutomationRouter';
import {IExecutorBaseABI} from './abi/IExecutorBase';
import {submitReport, type EvmClient, type SubmitOptions} from './checkUpkeep';
import {read} from './evm';

// The `AutomationRouter` report: route, chain selector, cron slot and the executor's payload.
const ROUTER_REPORT = parseAbiParameters(
  'bytes32 routeId, uint64 chainSelector, uint40 slotTimestamp, bytes payload',
);

export type RouterReport = {
  routeId: Hex;
  chainSelector: bigint;
  slotTimestamp: bigint;
  payload: Hex;
};

/// Route id of a job: the hash of its name, the one the workflow and the executor also go by.
export function routeIdOf(jobName: string): Hex {
  return keccak256(toHex(jobName));
}

/// Seconds a slot is set back from its scheduled time. The router rejects a slot later than
/// `block.timestamp`, and the gas estimate can run on a block mined before the tick.
export const SLOT_DELAY_SECONDS = 60n;

/// Cron slot of a trigger, in seconds, which the router uses to reject replays: the scheduled
/// time of the tick, set back by `SLOT_DELAY_SECONDS`. `undefined` if the trigger carries none.
export function cronSlot(payload?: CronPayload): bigint | undefined {
  const scheduled = payload?.scheduledExecutionTime?.seconds;
  return scheduled === undefined ? undefined : scheduled - SLOT_DELAY_SECONDS;
}

export function encodeRouterReport({
  routeId,
  chainSelector,
  slotTimestamp,
  payload,
}: RouterReport): Hex {
  return encodeAbiParameters(ROUTER_REPORT, [
    routeId,
    chainSelector,
    Number(slotTimestamp),
    payload,
  ]);
}

/// Sends `payload` to `executor` through its router: reads the router from the executor and the
/// forwarder and chain selector from the router, then signs and writes the router report with
/// `submitReport`, estimating as the forwarder. A route that doesn't expect this workflow fails
/// the estimate, so nothing is written. Returns the tx hash; throws if nothing was written or the
/// tx failed.
export function submitRoutedReport<TConfig>(
  runtime: Runtime<TConfig>,
  evmClient: EvmClient,
  {executor, ...route}: Omit<RouterReport, 'chainSelector'> & {executor: Hex},
  label: string,
  {gasLimit}: Pick<SubmitOptions, 'gasLimit'> = {},
): string {
  const router = read(runtime, evmClient, {
    abi: IExecutorBaseABI,
    address: executor,
    functionName: 'ROUTER',
  });
  const forwarder = read(runtime, evmClient, {
    abi: IAutomationRouterABI,
    address: router,
    functionName: 'forwarder',
  });
  const chainSelector = read(runtime, evmClient, {
    abi: IAutomationRouterABI,
    address: router,
    functionName: 'CHAIN_SELECTOR',
  });
  const report = encodeRouterReport({...route, chainSelector});
  return submitReport(runtime, evmClient, router, report, label, {from: forwarder, gasLimit});
}
