import {
  bigintToProtoBigInt,
  bytesToHex,
  cre,
  encodeCallMsg,
  hexToBase64,
  LAST_FINALIZED_BLOCK_NUMBER,
  TxStatus,
  type Runtime,
} from '@chainlink/cre-sdk';
import {EVM_PB} from '@chainlink/cre-sdk/pb';
import {decodeFunctionResult, encodeFunctionData, zeroAddress, type Hex} from 'viem';

import {IAaveCREReceiverABI} from './abi/IAaveCREReceiver';
import {RobotError} from './errors';
import {maxWriteGas} from './network';
import {
  CALL_GAS_DENOMINATOR,
  CALL_GAS_NUMERATOR,
  MAX_WRITE_GAS,
  WRITE_OVERHEAD_GAS,
} from './constants';

export type EvmClient = InstanceType<typeof cre.capabilities.EVMClient>;

/// How `onReport` is estimated and written. Defaults suit a permissionless `onReport`; a robot
/// pinning the forwarder passes it as `from`.
export type SubmitOptions = {
  from?: Hex;
  gasLimit?: bigint;
};

// The forwarder passes `rawReport[45:109]` to `onReport` as `metadata`: workflow id, name,
// owner and report id.
const FORWARDER_METADATA_START = 45;
const FORWARDER_METADATA_END = 109;

/// Block a read runs at: a block number, or `'finalized'` for the last finalized block.
export type ReadBlock = bigint | 'finalized';

/// Calls `checkUpkeep(checkData)` on the robot, at `block` if given (latest block otherwise).
/// Returns `performData` if the robot wants `onReport` submitted this tick, or `null` if not.
/// Throws a `CHECK_UPKEEP_FAILED` `RobotError` if the call fails or returns no data.
/// `onReport` is always estimated on the latest block: a robot read at `'finalized'` keeps
/// reporting upkeep until its last action is finalized, so a run in between fails the estimate.
export function shouldSubmit<TConfig>(
  runtime: Runtime<TConfig>,
  evmClient: EvmClient,
  robotAddress: string,
  checkData: Hex,
  label: string,
  block?: ReadBlock,
): Hex | null {
  const calldata = encodeFunctionData({
    abi: IAaveCREReceiverABI,
    functionName: 'checkUpkeep',
    args: [checkData],
  });
  let data: Hex;
  try {
    const call = evmClient
      .callContract(runtime, {
        call: encodeCallMsg({from: zeroAddress, to: robotAddress as Hex, data: calldata}),
        ...(block === undefined
          ? {}
          : {
              blockNumber:
                block === 'finalized' ? LAST_FINALIZED_BLOCK_NUMBER : bigintToProtoBigInt(block),
            }),
      })
      .result();
    data = bytesToHex(call.data);
  } catch (e) {
    throw new RobotError('CHECK_UPKEEP_FAILED', label, `checkUpkeep call failed: ${e}`);
  }
  if (data === '0x') {
    throw new RobotError('CHECK_UPKEEP_FAILED', label, 'checkUpkeep returned no data');
  }

  const [upkeepNeeded, performData] = decodeFunctionResult({
    abi: IAaveCREReceiverABI,
    functionName: 'checkUpkeep',
    data,
  });
  runtime.log(`[${label}] checkUpkeep → upkeepNeeded=${upkeepNeeded}`);
  return upkeepNeeded ? performData : null;
}

/// Estimates `onReport(metadata, performData)` on the robot as `from` would call it.
/// Returns the gas; throws an `ESTIMATE_REVERTED` `RobotError` if the call would revert.
export function estimateOnReport<TConfig>(
  runtime: Runtime<TConfig>,
  evmClient: EvmClient,
  robotAddress: string,
  performData: Hex,
  label: string,
  {from = zeroAddress, metadata = '0x'}: {from?: Hex; metadata?: Hex} = {},
): bigint {
  const data = encodeFunctionData({
    abi: IAaveCREReceiverABI,
    functionName: 'onReport',
    args: [metadata, performData],
  });
  try {
    const {gas} = evmClient
      .estimateGas(runtime, {msg: encodeCallMsg({from, to: robotAddress as Hex, data})})
      .result();
    runtime.log(`[${label}] estimateGas(onReport) = ${gas}`);
    return gas;
  } catch (e) {
    throw new RobotError('ESTIMATE_REVERTED', label, `onReport estimate failed: ${e}`);
  }
}

/// Gas a write needs for `onReport` to get `estimate`: the forwarder's overhead plus what it
/// keeps back from its call to the robot.
export function requiredWriteGas(estimate: bigint): bigint {
  return (estimate * CALL_GAS_NUMERATOR) / CALL_GAS_DENOMINATOR + WRITE_OVERHEAD_GAS;
}

/// Whether an `onReport` estimate fits a write of `gasLimit` gas.
export function fitsWriteQuota(estimate: bigint, gasLimit: bigint = MAX_WRITE_GAS): boolean {
  return requiredWriteGas(estimate) <= gasLimit;
}

/// Signs `performData`, estimates `onReport` with the signed report's metadata, then writes the
/// report directly to the robot (no MailboxCRE indirection). The estimate only gates the write:
/// nothing is written if `onReport` would revert or not fit `gasLimit` (the chain's CRE quota by
/// default). The write sends no `gasConfig` unless `gasLimit` is given, so the DON applies its
/// default, which is the quota; requesting exactly Ethereum's per-transaction cap explicitly can be
/// rejected. Returns the tx hash; throws a `RobotError` if nothing was written (`ESTIMATE_REVERTED`,
/// `EXCEEDS_WRITE_QUOTA`), if the tx failed (`WRITE_FAILED`) or if `onReport` reverted inside it
/// (`REPORT_REVERTED`).
export function submitReport<TConfig>(
  runtime: Runtime<TConfig>,
  evmClient: EvmClient,
  robotAddress: string,
  performData: Hex,
  label: string,
  {from, gasLimit}: SubmitOptions = {},
): string {
  const report = runtime
    .report({
      encodedPayload: hexToBase64(performData),
      encoderName: 'evm',
      signingAlgo: 'ecdsa',
      hashingAlgo: 'keccak256',
    })
    .result();

  const metadata = bytesToHex(
    report.rawReport().subarray(FORWARDER_METADATA_START, FORWARDER_METADATA_END),
  );
  const estimate = estimateOnReport(runtime, evmClient, robotAddress, performData, label, {
    from,
    metadata,
  });
  const maxGas = gasLimit ?? maxWriteGas(evmClient);
  if (!fitsWriteQuota(estimate, maxGas)) {
    throw new RobotError(
      'EXCEEDS_WRITE_QUOTA',
      label,
      `estimate ${estimate} (${requiredWriteGas(estimate)} with forwarder overhead) exceeds max write gas ${maxGas}`,
    );
  }

  const writeResult = evmClient
    .writeReport(runtime, {
      receiver: robotAddress,
      report,
      ...(gasLimit === undefined ? {} : {gasConfig: {gasLimit: gasLimit.toString()}}),
    })
    .result();

  if (writeResult.txStatus !== TxStatus.SUCCESS) {
    throw new RobotError(
      'WRITE_FAILED',
      label,
      `writeReport status=${writeResult.txStatus} err=${writeResult.errorMessage ?? ''}`,
    );
  }
  if (!writeResult.txHash || writeResult.txHash.length === 0) {
    throw new RobotError('WRITE_FAILED', label, 'writeReport returned SUCCESS but no txHash');
  }
  const txHash = bytesToHex(writeResult.txHash);
  // The forwarder tx succeeds even when `onReport` reverts inside it.
  if (
    writeResult.receiverContractExecutionStatus === EVM_PB.ReceiverContractExecutionStatus.REVERTED
  ) {
    throw new RobotError('REPORT_REVERTED', label, `onReport reverted in tx ${txHash}`);
  }
  return txHash;
}
