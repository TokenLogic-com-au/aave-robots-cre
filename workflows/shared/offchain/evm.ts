import {
  bigintToProtoBigInt,
  bytesToHex,
  encodeCallMsg,
  LAST_FINALIZED_BLOCK_NUMBER,
  protoBigIntToBigint,
  type Runtime,
} from '@chainlink/cre-sdk';
import {
  decodeFunctionResult,
  encodeFunctionData,
  zeroAddress,
  type Abi,
  type ContractFunctionArgs,
  type ContractFunctionName,
  type ContractFunctionReturnType,
  type Hex,
} from 'viem';

import type {EvmClient} from './checkUpkeep';

type Read = 'view' | 'pure';

/// Block a read runs at: a block number, or `'finalized'` for the last finalized block.
export type ReadBlock = bigint | 'finalized';

/// A view call: `args` is required exactly when the function takes any.
export type ReadParams<
  TAbi extends Abi,
  TName extends ContractFunctionName<TAbi, Read>,
  TArgs extends ContractFunctionArgs<TAbi, Read, TName>,
> = {
  abi: TAbi;
  address: Hex;
  functionName: TName;
  /// Block to read at; the latest block if omitted.
  blockNumber?: ReadBlock;
} & (readonly [] extends TArgs ? {args?: TArgs} : {args: TArgs});

/// Calls a view function and decodes its result, typed from the ABI. Throws if the call reverts.
export function read<
  TConfig,
  const TAbi extends Abi,
  TName extends ContractFunctionName<TAbi, Read>,
  const TArgs extends ContractFunctionArgs<TAbi, Read, TName>,
>(
  runtime: Runtime<TConfig>,
  evmClient: EvmClient,
  {abi, address, functionName, args, blockNumber}: ReadParams<TAbi, TName, TArgs>,
): ContractFunctionReturnType<TAbi, Read, TName, TArgs> {
  const data = encodeFunctionData({abi, functionName, args} as never);
  const reply = evmClient
    .callContract(runtime, {
      call: encodeCallMsg({from: zeroAddress, to: address, data}),
      ...(blockNumber === undefined
        ? {}
        : {
            blockNumber:
              blockNumber === 'finalized'
                ? LAST_FINALIZED_BLOCK_NUMBER
                : bigintToProtoBigInt(blockNumber),
          }),
    })
    .result();
  return decodeFunctionResult({abi, functionName, data: bytesToHex(reply.data)} as never);
}

/// Number of the last finalized block, to pin every read of a run to the same state.
export function finalizedBlock<TConfig>(runtime: Runtime<TConfig>, evmClient: EvmClient): bigint {
  const {header} = evmClient
    .headerByNumber(runtime, {blockNumber: LAST_FINALIZED_BLOCK_NUMBER})
    .result();
  if (!header?.blockNumber) throw new Error('no finalized block header');
  return protoBigIntToBigint(header.blockNumber);
}
