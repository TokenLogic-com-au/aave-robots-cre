import {parseAbi} from 'viem';

/// What the workflows use of `ISGhoTopUpExecutor`.
export const ISGhoTopUpExecutorABI = parseAbi([
  'function getTopUp() view returns (uint256 amount, address source)',
  'function getBufferDays() view returns (uint256)',
  'function getMinBufferDays() view returns (uint256)',
  'function STEWARD() view returns (address)',
  'function SGHO() view returns (address)',
  'function GHO() view returns (address)',
]);
