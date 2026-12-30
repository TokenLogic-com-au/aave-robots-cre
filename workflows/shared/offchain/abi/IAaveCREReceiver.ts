import {parseAbi} from 'viem';

/// What the workflows use of `IAaveCREReceiver` (workflows/shared/src).
export const IAaveCREReceiverABI = parseAbi([
  'function checkUpkeep(bytes checkData) view returns (bool upkeepNeeded, bytes performData)',
  'function onReport(bytes metadata, bytes report)',
]);
