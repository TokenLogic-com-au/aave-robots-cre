import {getNetwork} from '@chainlink/cre-sdk';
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
