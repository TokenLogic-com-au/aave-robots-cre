import {parseAbi} from 'viem';

/// What the workflows use of `ISGhoTopUpExecutor`.
export const ISGhoTopUpExecutorABI = parseAbi([
  'struct TopUp { uint8 status; uint256 totalAssets; uint256 ghoBalance; uint16 targetRate; uint256 buffer; uint256 gap; uint256 amount; uint256 maxFundingAmount; uint256 lastFundingTimestamp; uint8 fundingType; address fundingAddress; }',
  'function getTopUp() view returns (TopUp)',
]);
