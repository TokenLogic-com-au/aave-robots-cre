import {parseAbi} from 'viem';

/// What the workflows use of the Aave v4 `IHub`.
export const IHubABI = parseAbi([
  'function getAssetCount() view returns (uint256)',
  'event MintFeeShares(uint256 indexed assetId, address indexed feeReceiver, uint256 shares, uint256 assets)',
]);
