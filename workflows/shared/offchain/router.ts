import type {CronPayload, Runtime} from '@chainlink/cre-sdk';
import {encodeAbiParameters, keccak256, parseAbi, parseAbiParameters, toHex, type Hex} from 'viem';

import {submitReport, type EvmClient, type SubmitOptions} from './checkUpkeep';
import {read} from './evm';

// What a routed job reads from its executor (`IExecutorBase`) and router (`IAutomationRouter`).
const EXECUTOR_ABI = parseAbi(['function ROUTER() view returns (address)']);
const ROUTER_ABI = parseAbi([
  'function FORWARDER() view returns (address)',
  'function CHAIN_SELECTOR() view returns (uint64)',
]);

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

/// Cron slot of a trigger, in seconds, which the router uses to reject replays. `undefined` if
/// the trigger carries none.
export function cronSlot(payload?: CronPayload): bigint | undefined {
  return payload?.scheduledExecutionTime?.seconds;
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
    abi: EXECUTOR_ABI,
    address: executor,
    functionName: 'ROUTER',
  });
  const forwarder = read(runtime, evmClient, {
    abi: ROUTER_ABI,
    address: router,
    functionName: 'FORWARDER',
  });
  const chainSelector = read(runtime, evmClient, {
    abi: ROUTER_ABI,
    address: router,
    functionName: 'CHAIN_SELECTOR',
  });
  const report = encodeRouterReport({...route, chainSelector});
  return submitReport(runtime, evmClient, router, report, label, {from: forwarder, gasLimit});
}
