import {parseAbi} from 'viem';

/// What the workflows use of `IExecutorBase` (workflows/shared/src).
export const IExecutorBaseABI = parseAbi(['function ROUTER() view returns (address)']);
