import {parseAbi} from 'viem';

/// What the workflows use of `IAutomationRouter` (workflows/automation-router/src).
export const IAutomationRouterABI = parseAbi([
  'function forwarder() view returns (address)',
  'function CHAIN_SELECTOR() view returns (uint64)',
]);
