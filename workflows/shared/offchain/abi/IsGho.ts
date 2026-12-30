import {parseAbi} from 'viem';

/// What the workflows use of `IsGho` (workflows/sgho-top-up/src).
export const IsGhoABI = parseAbi([
  'function totalAssets() view returns (uint256)',
  'function paused() view returns (bool)',
]);
