import {getNetwork, TxStatus} from '@chainlink/cre-sdk';
import type {EvmMock} from '@chainlink/cre-sdk/test';
import {
  bytesToHex,
  decodeAbiParameters,
  decodeFunctionData,
  encodeAbiParameters,
  hexToBytes,
  parseAbiParameters,
  toFunctionSelector,
  type Hex,
} from 'viem';
import {IAaveCREReceiverABI} from '../abi/IAaveCREReceiver';
import type {EvmClient} from '../checkUpkeep';
import {getEvmClient} from '../network';
import {RobotError} from '../errors';

const EMPTY_HASH = new Uint8Array(32);
const EMPTY_ADDR = new Uint8Array(20);

export function encodeCheckUpkeepResult(needed: boolean, performData: Hex): Uint8Array {
  return hexToBytes(encodeAbiParameters(parseAbiParameters('bool, bytes'), [needed, performData]));
}

export function encodeUint256Result(value: bigint): Uint8Array {
  return hexToBytes(encodeAbiParameters(parseAbiParameters('uint256'), [value]));
}

export const GET_ASSET_COUNT_SELECTOR = toFunctionSelector(
  'function getAssetCount() view returns (uint256)',
);
export const CHECK_UPKEEP_SELECTOR = toFunctionSelector(
  'function checkUpkeep(bytes) view returns (bool, bytes)',
);

/// Hash of the tx a mocked write lands in.
export const TEST_TX_HASH: Hex = `0xab${'cd'.repeat(31)}`;

/// Metadata of a report signed by the test runtime, as the forwarder passes it to `onReport`:
/// the runtime fills report header byte i with i, and the metadata is bytes 45-108.
export const TEST_REPORT_METADATA = bytesToHex(Uint8Array.from({length: 64}, (_, i) => 45 + i));

/// The `RobotError` `fn` throws; rethrows anything else.
export function robotErrorOf(fn: () => unknown): RobotError {
  try {
    fn();
  } catch (e) {
    if (e instanceof RobotError) return e;
    throw e;
  }
  throw new Error('expected a RobotError, nothing was thrown');
}

export type CallContractInput = {call: {data: Uint8Array; to: Uint8Array}};

export function chainSelectorOf(chainName: string, isTestnet = false): bigint {
  const network = getNetwork({chainFamily: 'evm', chainSelectorName: chainName, isTestnet});
  if (!network) throw new Error(`unknown chain ${chainName}`);
  return network.chainSelector.selector;
}

/// EVM client of a chain, built the way the workflow handlers build it.
export function testEvmClient(chainName: string, isTestnet = false): EvmClient {
  const evmClient = getEvmClient({chainName, isTestnet});
  if (!evmClient) throw new Error(`unknown chain ${chainName}`);
  return evmClient;
}

/// An `onReport` estimate a mocked write saw.
export type OnReportEstimate = {from: Hex; to: Hex; metadata: Hex; report: Hex};

/// A report a mocked write wrote; `gasLimit` only when the write requested one.
export type ReportWrite = {receiver: Hex; gasLimit?: bigint};

/// `writeReport` reply of a write that landed in `TEST_TX_HASH`.
export function writeSuccess() {
  return {txStatus: TxStatus.SUCCESS, txHash: hexToBytes(TEST_TX_HASH)};
}

/// Mocks a write that succeeds: `estimateGas` answers `gas` for `onReport` and `writeReport`
/// lands in `TEST_TX_HASH`. Returns every estimate and write seen, so a test can assert what
/// was sent, or that nothing was. Override `estimateGas` or `writeReport` afterwards for the
/// failure a test is about.
/// @dev The replies are the plain objects the mock accepts at runtime, which its types (the
/// protobuf messages or their JSON form) don't describe; hence the casts.
export function mockWrite(evmMock: EvmMock, {gas = 100_000n}: {gas?: bigint} = {}) {
  const estimates: OnReportEstimate[] = [];
  const writes: ReportWrite[] = [];
  evmMock.estimateGas = (req) => {
    const {functionName, args} = decodeFunctionData({
      abi: IAaveCREReceiverABI,
      data: bytesToHex(req.msg!.data),
    });
    if (functionName !== 'onReport') throw new Error(`mockWrite: estimated ${functionName}`);
    estimates.push({
      from: bytesToHex(req.msg!.from),
      to: bytesToHex(req.msg!.to),
      metadata: args[0],
      report: args[1],
    });
    return {gas} as never;
  };
  evmMock.writeReport = (input) => {
    const gasLimit = input.gasConfig?.gasLimit;
    writes.push({
      receiver: bytesToHex(input.receiver!),
      ...(gasLimit === undefined ? {} : {gasLimit: BigInt(gasLimit)}),
    });
    return writeSuccess() as never;
  };
  return {estimates, writes};
}

/// `callContract` mock answering `checkUpkeep` only, with the given result. `onCheckData`
/// receives the `checkData` of each call.
export function checkUpkeepMock(
  upkeepNeeded: boolean,
  performData: Hex = '0x',
  onCheckData?: (checkData: Hex) => void,
) {
  return (req: CallContractInput): {data: Uint8Array} => {
    const data = bytesToHex(req.call.data);
    if (data.slice(0, 10).toLowerCase() !== CHECK_UPKEEP_SELECTOR) {
      throw new Error(`checkUpkeepMock: unmocked selector ${data.slice(0, 10)}`);
    }
    const [checkData] = decodeFunctionData({abi: IAaveCREReceiverABI, data}).args as [Hex];
    onCheckData?.(checkData);
    return {data: encodeCheckUpkeepResult(upkeepNeeded, performData)};
  };
}

export type HubAssetPair = {hub: Hex; assetId: bigint};

const ASSET_REF_ARRAY_TYPE = parseAbiParameters('(address hub, uint256 assetId)[]');

export function encodePairs(pairs: HubAssetPair[]): Hex {
  return encodeAbiParameters(ASSET_REF_ARRAY_TYPE, [pairs]);
}

export function decodePairs(data: Hex): HubAssetPair[] {
  const [pairs] = decodeAbiParameters(ASSET_REF_ARRAY_TYPE, data);
  return pairs as unknown as HubAssetPair[];
}

export function dispatchCallContract(handlers: {
  getAssetCount?: () => bigint;
  checkUpkeep?: (pairs: HubAssetPair[]) => {upkeepNeeded: boolean; mintable: HubAssetPair[]};
}) {
  return (req: CallContractInput): {data: Uint8Array} => {
    const data = ('0x' +
      Array.from(req.call.data)
        .map((b) => b.toString(16).padStart(2, '0'))
        .join('')) as Hex;
    const selector = data.slice(0, 10).toLowerCase();

    if (selector === GET_ASSET_COUNT_SELECTOR && handlers.getAssetCount) {
      return {data: encodeUint256Result(handlers.getAssetCount())};
    }
    if (selector === CHECK_UPKEEP_SELECTOR && handlers.checkUpkeep) {
      const [checkData] = decodeFunctionData({abi: IAaveCREReceiverABI, data}).args as [Hex];
      const pairs = decodePairs(checkData);
      const {upkeepNeeded, mintable} = handlers.checkUpkeep(pairs);
      return {data: encodeCheckUpkeepResult(upkeepNeeded, encodePairs(mintable))};
    }
    throw new Error(`dispatchCallContract: unmocked selector ${selector}`);
  };
}

export type MockLog = ReturnType<typeof mockLog>;

export function mockLog(params: {address: Hex; topics: readonly Hex[]; data: Hex}) {
  return {
    address: hexToBytes(params.address),
    topics: params.topics.map((t) => hexToBytes(t)),
    txHash: EMPTY_HASH,
    blockHash: EMPTY_HASH,
    data: hexToBytes(params.data),
    eventSig: params.topics.length > 0 ? hexToBytes(params.topics[0]) : EMPTY_HASH,
    txIndex: 0,
    index: 0,
    removed: false,
  };
}

export function mockReceipt(params: {txHash: Hex; logs?: MockLog[]; status?: bigint}) {
  return {
    status: params.status ?? 1n,
    gasUsed: 100_000n,
    txIndex: 0n,
    blockHash: EMPTY_HASH,
    logs: params.logs ?? [],
    txHash: hexToBytes(params.txHash),
    contractAddress: EMPTY_ADDR,
  };
}
