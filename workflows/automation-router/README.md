# Automation Router

The CRE entry point of a chain for jobs whose call needs a permission. The router verifies that a report comes from the workflow registered for its route, targets this chain and is fresh, then passes the payload to the route's executor. It holds no roles, is not meant to hold funds, and does not interpret the payload.

One router is deployed per chain and shared by every such job.

```
CRE workflow → KeystoneForwarder → AutomationRouter → executor (one permission) → steward
```

## When a job uses the router

The deciding question is whether an arbitrary caller, choosing the worst possible inputs, could cause a loss.

| Path                         | Use it when                                                              | Shape                                                |
| ---------------------------- | ------------------------------------------------------------------------ | ---------------------------------------------------- |
| 1. Simple robot              | The function is open to anyone and no caller-chosen input can cause harm | The forwarder calls the robot directly               |
| 2. Router + executor         | The call requires a role                                                 | Workflow, router, executor holding one role          |
| 3. Router + guardian adapter | The call requires the guardian slot                                      | The same, with the adapter holding the guardian slot |

Path 1 robots do not use the router: there is no permission to protect, so it would only add contracts to maintain.

A permissionless function is not necessarily safe to automate on path 1. If the caller chooses an amount, a route, a slippage or a recipient, the job is treated as privileged and goes through the router.

## Components

Every privileged job has the same four components, and each one trusts only the one before it.

| Component    | What it is                                          | Responsibility                                         | What it holds                                                             |
| ------------ | --------------------------------------------------- | ------------------------------------------------------ | ------------------------------------------------------------------------- |
| CRE workflow | Off-chain code run on a schedule by Chainlink's DON | Reads the chain, computes the request, signs a report  | Nothing: no key, no funds, no role                                        |
| Router       | This contract                                       | Verifies the report comes from the expected workflow   | No funds and no roles: only the routes and the last slot executed on each |
| Executor     | One small contract per job                          | Validates the request for its job, then makes the call | Exactly one permission on one contract                                    |
| Steward      | The DAO contract that moves funds                   | Enforces the hard limits: cap, cooldown, destination   | The bounded power itself                                                  |

This separation has three consequences:

- A compromised job is contained. Each executor holds one permission, so a bad report on one route cannot affect another.
- The routes of a chain say which workflow can trigger which executor. They cannot be listed on-chain: the current set is rebuilt from the `RouteSet` and `RouteRemoved` events.
- The workflow is treated as untrusted. Limits are enforced on-chain, so the worst case of a fully compromised workflow is bounded by the steward's limits and can be stated per job.

## Checks in `onReport`

A report is `abi.encode(bytes32 routeId, uint64 chainSelector, uint40 slotTimestamp, bytes payload)`. Any failed check reverts the call before the executor is reached.

| #   | Check                                                           | Error                           |
| --- | --------------------------------------------------------------- | ------------------------------- |
| 1   | The caller is the forwarder                                     | `InvalidForwarder`              |
| 2   | The router is not paused                                        | `RouterIsPaused`                |
| 3   | The report targets this chain                                   | `InvalidChainSelector`          |
| 4   | The route exists and is not paused                              | `UnknownRoute`, `RouteIsPaused` |
| 5   | The workflow id, name and owner in the metadata match the route | `InvalidWorkflow`               |
| 6   | The slot is newer than the last one executed on the route       | `StaleReport`                   |
| 7   | The slot is at most 5 minutes ahead of the block timestamp      | `FutureReport`                  |
| 8   | The slot is not older than the route's max report age           | `ExpiredReport`                 |

The router then records the slot, calls `execute(payload)` on the route's executor and emits `ReportExecuted`.

Production metadata is 64 bytes: workflow id (32), workflow name (10), workflow owner (20) and report id (2). Metadata shorter than 62 bytes is rejected with `InvalidMetadataLength`.

### Slot timestamps

The slot timestamp is the time a cron tick was scheduled for. It does not depend on a node's clock, so every node of the DON signs the same value.

- A slot can be up to 5 minutes ahead of the block timestamp (`MAX_SLOT_DRIFT`). A report is estimated on the latest block, which can be older than the tick, so a strict check would reject reports sent right at the tick. The bound still stops a report from moving the last slot of a route far into the future.
- A route executes at most one report per tick.
- A delivery that reverts does not record its slot. The same report can be delivered again, by anyone, until a newer one is executed or the max report age passes. Executors must therefore validate the request at execution time and tolerate a late delivery.
- Once a newer slot is executed, an older report can no longer be executed.

`onReport` is also `nonReentrant`: an executor cannot deliver another report from inside its `execute`.

## Routes

A route is identified by a `bytes32` id chosen at registration: by convention, the hash of the job's name. The same name is used for the workflow, the route, the executor, alerts and runbooks.

| Field               | Description                                                                               |
| ------------------- | ----------------------------------------------------------------------------------------- |
| `workflowId`        | The CRE workflow id. It changes every time the workflow is redeployed                     |
| `workflowOwner`     | The owner of the workflow in the CRE WorkflowRegistry                                     |
| `workflowName`      | The name as encoded in the metadata: the first 10 characters of its hex-encoded sha256    |
| `executor`          | The contract the route passes payloads to. Its `ROUTER` must be this router               |
| `lastSlotTimestamp` | The slot of the last report executed. Initialised to the timestamp of the block it is set |
| `maxReportAge`      | How long after its slot a report can still be executed, in seconds                        |
| `paused`            | Whether the route rejects reports                                                         |

Routes are set and removed, not updated: changing a route means removing it and setting it again. Redeploying a workflow changes its id, so it needs the owner to remove the route and set it again with the new id. A newly set route only accepts reports whose slot is after the block it was set in, so a report signed earlier cannot be executed after a remove and set.

## Access control

| Action                                             | Caller            |
| -------------------------------------------------- | ----------------- |
| `setRoute`, `removeRoute`                          | Owner             |
| `setForwarder`                                     | Owner             |
| `pauseRoute`, `pause` (one route or all routes)    | Owner or guardian |
| `unpauseRoute`, `unpause`                          | Owner             |
| `updateGuardian`                                   | Owner or guardian |
| `emergencyTokenTransfer`, `emergencyEtherTransfer` | Anyone            |

On Ethereum the owner is the Aave governance executor (`GovernanceV3Ethereum.EXECUTOR_LVL_1`) and the guardian is the Aave Governance Guardian (`GovernanceV3Ethereum.GOVERNANCE_GUARDIAN`), so setting, removing and unpausing a route each take a governance proposal.

The guardian can pause so that a job can be stopped quickly. Only the owner can unpause: a compromised guardian can stop jobs but cannot restart one that was stopped for a reason.

The router is not meant to hold funds. Anyone can call the two rescue functions, which send tokens or ether it holds by mistake to the Aave Collector, set at deployment. The recipient is fixed, so a rescue needs no vote.

## Dependency on CRE

CRE is the default for privileged jobs because no key is held by a bot: Chainlink's nodes sign the report jointly. It is also a single vendor, so the design limits what depends on it.

- The router is the only contract aware of CRE. Executors and stewards only know that the router called them.
- If Chainlink replaces its forwarder, the owner calls `setForwarder`. No executor is redeployed and no role is regranted.
- Replacing CRE altogether requires a new router. Since an executor's `ROUTER` is immutable, it also requires new executors and regranting their roles.
- Every job keeps a manual path: the holder of the role can call the steward directly.

## Design notes

- Metadata is decoded in the contract instead of inheriting Chainlink's `ReceiverTemplate`, which validates a single workflow and does not pass the metadata on.
- The slot is bounded on both sides, not only required to increase.
- Routes are set and removed instead of updated in place, the pattern Aave contracts use for configuration.

## Testing

```bash
# from the repo root
forge test --match-path 'workflows/automation-router/tests/*' --no-match-contract Fork -vvv

# fork test: delivers reports through the KeystoneForwarder deployed on Ethereum (needs RPC_MAINNET)
forge test --match-contract AutomationRouterForkTest -vvv
```

## Deployment

```bash
make deploy-automation-router env=Mainnet dry=1   # simulate
make deploy-automation-router env=Mainnet         # broadcast and verify
```

The script deploys on Ethereum only. Another chain needs its forwarder and chain selector added to the script.
