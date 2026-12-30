import type {Hex} from 'viem';

import {shouldSubmit, submitReport} from './checkUpkeep';
import {configSchema, type Config, type NetworkConfig} from './config';
import {EMPTY_CHECK_DATA} from './constants';
import {createNetworkHandler, initCronWorkflow, type DeployedNetwork} from './network';

export type UpkeepWorkflowOptions = {
  /// Result of a run that found nothing to do, e.g. 'No action needed'.
  idle: string;
  /// What a run that wrote did, e.g. 'actions performed'. The tx hash is appended.
  done: string;
  /// `checkData` the receiver's `checkUpkeep` is called with. Empty by default, for a receiver
  /// that holds its own targets.
  checkData?: Hex;
  /// Calls `checkUpkeep` at the last finalized block instead of the latest one. Off by default:
  /// the write is always estimated on the latest block, so a robot that acted in a block not yet
  /// finalized fails that estimate until it is. Only for a cron slower than the chain's finality.
  finalized?: boolean;
};

/// The whole workflow of a robot whose receiver decides everything on-chain: on each cron tick
/// and network, call `checkUpkeep` and, if upkeep is needed, sign its `performData` and write it
/// to the receiver. The write is estimated as the network's `forwarder` if it has one. Returns
/// what a robot's `workflow.ts` exports. A robot that reads more, logs events or goes through a
/// router builds on `checkUpkeep.ts` and `network.ts` directly instead.
export function createUpkeepWorkflow({
  idle,
  done,
  checkData = EMPTY_CHECK_DATA,
  finalized = false,
}: UpkeepWorkflowOptions) {
  const createReceiverHandler = (network: DeployedNetwork<NetworkConfig>) => {
    const label = `${network.chainName}:${network.receiver}`;
    return createNetworkHandler<Config>(network, label, (runtime, evmClient) => {
      const performData = shouldSubmit(
        runtime,
        evmClient,
        network.receiver,
        checkData,
        label,
        finalized ? 'finalized' : undefined,
      );
      if (!performData) return idle;

      const txHash = submitReport(runtime, evmClient, network.receiver, performData, label, {
        from: network.forwarder,
      });
      return `${done}, tx=${txHash}`;
    });
  };

  /// One cron trigger per network with a deployed receiver.
  const initWorkflow = (config: Config) => initCronWorkflow(config, createReceiverHandler);

  return {configSchema, createReceiverHandler, initWorkflow};
}
