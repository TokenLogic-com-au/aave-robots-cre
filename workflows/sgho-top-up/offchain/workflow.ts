import {
  bigintToProtoBigInt,
  bytesToHex,
  encodeCallMsg,
  LAST_FINALIZED_BLOCK_NUMBER,
  protoBigIntToBigint,
  type CronPayload,
  type Runtime,
} from '@chainlink/cre-sdk';
import {
  decodeFunctionResult,
  encodeAbiParameters,
  encodeFunctionData,
  formatUnits,
  parseAbiParameters,
  zeroAddress,
  type ContractFunctionName,
  type ContractFunctionReturnType,
  type Hex,
} from 'viem';

import {ISGhoTopUpReceiverABI} from '../../shared/offchain/abi/ISGhoTopUpReceiver';
import {shouldSubmit, submitReport, type EvmClient} from '../../shared/offchain/checkUpkeep';
import {type Config, configSchema} from '../../shared/offchain/config';
import {
  createNetworkHandler,
  initCronWorkflow,
  type DeployedNetwork,
} from '../../shared/offchain/network';

export {configSchema};

type ActiveNetwork = DeployedNetwork<Config['evms'][number]>;

type ReceiverView = ContractFunctionName<typeof ISGhoTopUpReceiverABI, 'view' | 'pure'>;
type ReceiverResult<TName extends ReceiverView> = ContractFunctionReturnType<
  typeof ISGhoTopUpReceiverABI,
  'view' | 'pure',
  TName
>;

// `ISGhoTopUpReceiver.Status` and `FundingType`, in declaration order.
export const STATUS = [
  'READY',
  'PAUSED',
  'NO_GAP',
  'FUNDING_DELAY',
  'ABOVE_MAX_FUNDING',
  'INSUFFICIENT_FUNDS',
] as const;
const FUNDING_TYPE = ['GHO', 'A_TOKEN', 'VAULT'] as const;

const SLOT_TYPE = parseAbiParameters('uint40');
const GHO_DECIMALS = 18;

export function encodeSlot(slotTimestamp: bigint): Hex {
  return encodeAbiParameters(SLOT_TYPE, [Number(slotTimestamp)]);
}

function readReceiver<TName extends ReceiverView>(
  runtime: Runtime<Config>,
  evmClient: EvmClient,
  receiver: Hex,
  functionName: TName,
  blockNumber?: bigint,
): ReceiverResult<TName> {
  const data = encodeFunctionData({abi: ISGhoTopUpReceiverABI, functionName} as never);
  const reply = evmClient
    .callContract(runtime, {
      call: encodeCallMsg({from: zeroAddress, to: receiver, data}),
      ...(blockNumber === undefined ? {} : {blockNumber: bigintToProtoBigInt(blockNumber)}),
    })
    .result();
  return decodeFunctionResult({
    abi: ISGhoTopUpReceiverABI,
    functionName,
    data: bytesToHex(reply.data),
  } as never) as ReceiverResult<TName>;
}

function finalizedBlock(runtime: Runtime<Config>, evmClient: EvmClient): bigint {
  const {header} = evmClient
    .headerByNumber(runtime, {blockNumber: LAST_FINALIZED_BLOCK_NUMBER})
    .result();
  if (!header?.blockNumber) throw new Error('no finalized block header');
  return protoBigIntToBigint(header.blockNumber);
}

const gho = (amount: bigint) => formatUnits(amount, GHO_DECIMALS);

// Reads and decides at one finalized block; the receiver checks the amount again at execution.
export function runForNetwork(
  runtime: Runtime<Config>,
  evmClient: EvmClient,
  network: ActiveNetwork,
  label: string,
  payload?: CronPayload,
): string {
  const slot = payload?.scheduledExecutionTime?.seconds;
  if (slot === undefined) {
    runtime.log(`[${label}] trigger has no cron slot — skipping`);
    return 'No cron slot';
  }

  const blockNumber = finalizedBlock(runtime, evmClient);
  const topUp = readReceiver(runtime, evmClient, network.receiver, 'getTopUp', blockNumber);
  const status = STATUS[topUp.status];
  runtime.log(
    `[${label}] block=${blockNumber} status=${status}` +
      ` | owed=${gho(topUp.totalAssets)} held=${gho(topUp.ghoBalance)}` +
      ` | rate=${topUp.targetRate}bps buffer=${gho(topUp.buffer)} topUp=${gho(topUp.amount)}`,
  );
  if (status !== 'READY') return `No top-up: ${status}`;

  const performData = shouldSubmit(
    runtime,
    evmClient,
    network.receiver,
    encodeSlot(slot),
    label,
    blockNumber,
  );
  if (!performData) return 'No top-up';

  const from = readReceiver(runtime, evmClient, network.receiver, 'FORWARDER');
  const txHash = submitReport(runtime, evmClient, network.receiver, performData, label, {from});
  if (!txHash) return 'submit skipped';

  const source = `${FUNDING_TYPE[topUp.fundingType]} ${topUp.fundingAddress}`;
  runtime.log(`[${label}] funded ${gho(topUp.amount)} GHO from ${source} | tx=${txHash}`);
  return `funded ${topUp.amount} from ${source}, tx=${txHash}`;
}

export const createReceiverHandler = (network: ActiveNetwork) => {
  const label = `${network.chainName}:${network.receiver}`;
  return createNetworkHandler<Config, CronPayload>(network, label, (runtime, evmClient, payload) =>
    runForNetwork(runtime, evmClient, network, label, payload),
  );
};

export const initWorkflow = (config: Config) => initCronWorkflow(config, createReceiverHandler);
