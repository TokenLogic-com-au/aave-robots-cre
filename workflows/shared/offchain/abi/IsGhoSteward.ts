import {parseAbi} from 'viem';

/// What the workflows use of `IsGhoSteward` (workflows/sgho-top-up/src).
export const IsGhoStewardABI = parseAbi(['function getMaxFundingAmount() view returns (uint256)']);
