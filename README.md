# aave-robots-cre

On-chain receivers and off-chain Chainlink Runtime Environment (CRE) workflows for Aave automation robots.

This repo is the long-term home for **all** Aave CRE automations. Each robot lives in its own folder under `workflows/`, with the Solidity contracts, tests, deploy script, and TypeScript CRE workflow co-located so it's self-contained.

## Robots

| Robot            | Folder                                                       | What it does                                                                       |
| ---------------- | ------------------------------------------------------------ | ---------------------------------------------------------------------------------- |
| FeeSharesMinter  | [`workflows/fee-shares-minter`](workflows/fee-shares-minter) | Mints accrued fee shares on Aave v4 hubs once a configurable threshold is crossed. |
| SGhoTopUp        | [`workflows/sgho-top-up`](workflows/sgho-top-up)             | Tops sGHO up from the Collector to what it owes plus two days of yield.            |
| AutomationRouter | [`workflows/automation-router`](workflows/automation-router) | Not a robot: the CRE entry point of a chain for the jobs that need a permission.   |

See each robot's README for the contract design, test instructions, deploy flow and CRE workflow config.

## Layout

```
workflows/
├── project.yaml, secrets.yaml         # CRE project-wide settings (rpcs, secret refs)
├── shared/                            # reused across every robot
│   ├── src/
│   │   ├── IReceiver.sol              # vendored Chainlink keystone interface
│   │   ├── IAaveCREReceiver.sol       # IReceiver + checkUpkeep
│   │   ├── WorkflowsBase.sol          # base of a robot the forwarder calls directly
│   │   ├── GasCappedWorkflowsBase.sol # WorkflowsBase + gas price cap on checkUpkeep
│   │   ├── IdPausable.sol             # per-id pause     (proposals, payloads)
│   │   └── ExecutorBase.sol           # base of a robot a router calls, for jobs that need a role
│   ├── scripts/
│   │   └── GovernanceOwners.sol       # owner / guardian per chain for deploy scripts
│   ├── tests/                         # forge tests of the shared contracts
│   └── offchain/
│       ├── constants.ts               # write gas quota, forwarder overhead, schedules
│       ├── checkUpkeep.ts             # checkUpkeep → estimate → sign → writeReport helpers
│       ├── upkeep.ts                  # the whole workflow of a checkUpkeep → onReport robot
│       ├── evm.ts                     # typed view calls and the finalized block
│       ├── router.ts                  # report envelope and write for jobs behind a router
│       ├── network.ts                 # EVM client, per-network handler and cron wiring
│       ├── config.ts                  # zod config schemas (addresses, networks)
│       ├── testing/                   # mocks shared by every offchain test
│       └── tests/                     # bun tests of the shared helpers
└── <robot-name>/                      # one folder per robot — onchain + offchain co-located
    ├── README.md                      # robot-specific docs
    ├── src/                           # Solidity contracts
    ├── tests/                         # Solidity tests (unit + fork)
    ├── scripts/                       # forge deploy scripts
    └── offchain/                      # the CRE workflow (main.ts, workflow.yaml, configs, …)
```

The TypeScript of every robot and of `shared/` is one npm package, at the repo root: one `package.json`, one lockfile, one `tsconfig.json` and one `node_modules`.

## On-chain contracts — which base to inherit

A robot takes one of two shapes, decided by one question: could anyone calling the target function, with the worst inputs, cost the protocol anything?

|                 | Forwarder calls the robot                                                 | Forwarder calls a router, which calls the robot                    |
| --------------- | ------------------------------------------------------------------------- | ------------------------------------------------------------------ |
| Use it when     | the target function is open to anyone and no caller-chosen input can harm | the call needs a role, or an input the caller picks can cost funds |
| Base contract   | [`WorkflowsBase`](workflows/shared/src/WorkflowsBase.sol)                 | [`ExecutorBase`](workflows/shared/src/ExecutorBase.sol)            |
| Entry point     | `onReport`, callable by anyone                                            | `execute`, callable only by the router                             |
| Holds a role    | no                                                                        | exactly one                                                        |
| Off-chain write | `createUpkeepWorkflow` or `submitReport`                                  | `submitRoutedReport`                                               |

### `WorkflowsBase` — robots the forwarder calls directly

Every new robot the forwarder calls directly MUST inherit [`WorkflowsBase`](workflows/shared/src/WorkflowsBase.sol), which implements [`IAaveCREReceiver`](workflows/shared/src/IAaveCREReceiver.sol) and the parts every robot repeats: `OwnableWithGuardian` access control, `Rescuable` with the owner as rescue guardian, ERC165 and a global automation pause (`pauseAutomation()` by the owner or guardian, `unpauseAutomation()` by the owner). Robots implement `_onReport` and `_checkUpkeep`; while the automation is paused `checkUpkeep` reports no upkeep and `onReport` reverts. Robots gated on the gas price inherit [`GasCappedWorkflowsBase`](workflows/shared/src/GasCappedWorkflowsBase.sol) instead, and robots that pause single proposals / payloads also mix in [`IdPausable`](workflows/shared/src/IdPausable.sol).

`FeeSharesMinter` predates the base: it implements `IAaveCREReceiver` itself, with its own owner / guardian and no global automation pause.

`IAaveCREReceiver` exposes two surfaces:

- `onReport(metadata, report)` — from `IReceiver`. The CRE forwarder calls this when a workflow delivers a signed report. `metadata` carries the workflow id, owner and name; the forwarder identity is `msg.sender`. Implementations choose between permissioned (validate the metadata fields against an allowlist and pin `msg.sender` to a configured forwarder address) and permissionless (ignore both) depending on whether restricting _delivery_ offers any security on top of the action itself.
- `checkUpkeep(checkData) → (upkeepNeeded, performData)` — borrowed from the legacy Chainlink Automation interface. The off-chain workflow uses it as a cheap read-only probe: if `upkeepNeeded`, it signs `performData` and submits it as `report`.

The Solidity interface is the single source of truth for both sides. The off-chain code imports its ABIs from [`workflows/shared/offchain/abi/`](workflows/shared/offchain/abi): one small hand-written file per contract, holding only the functions, events and errors the workflows use (e.g. [`IAaveCREReceiver.ts`](workflows/shared/offchain/abi/IAaveCREReceiver.ts)). [`check-abis.mjs`](workflows/shared/offchain/check-abis.mjs) checks every one of them against the foundry build artifact of the contract:

```bash
npm run check-abis   # runs `forge build`, then checks workflows/shared/offchain/abi/*.ts against it
```

To use another contract, add `abi/<Contract>.ts` exporting `<Contract>ABI` with the signatures needed, or add a signature to the existing file; the check picks new files up by name. CI fails if a signature doesn't match the Solidity sources.

### `ExecutorBase` — robots behind a router

A job whose call needs a role does not receive reports itself. The forwarder delivers the report to the chain's router, which checks that it comes from the workflow the job expects and passes its payload on to the job's executor. The executor inherits [`ExecutorBase`](workflows/shared/src/ExecutorBase.sol): it takes the router in its constructor, accepts `execute(payload)` from the router only, and implements `_execute`. It holds the job's one permission and nothing else: no owner, guardian or automation pause of its own, since stopping a job is done on the router or by revoking the role.

The router is the [`AutomationRouter`](workflows/automation-router), one per chain. Its README lists the checks it makes on a report and how routes are managed. Off-chain, [`router.ts`](workflows/shared/offchain/router.ts) has the report envelope and the write (`submitRoutedReport`).

## Workflow ownership

CRE workflows are registered and owned by a multisig Safe on the Chainlink [`WorkflowRegistry`](https://github.com/smartcontractkit/chainlink-evm/blob/develop/contracts/cre/src/v2/WorkflowRegistry.sol) (Ethereum mainnet, `0x4Ac54353FA4Fa961AfcC5ec4B118596d3305E7e5`). The Safe is the registry-level workflow owner, so workflow lifecycle actions (register/update, activate, pause, delete) are produced as unsigned transactions and proposed through the Safe. See the per-robot offchain README for the `--unsigned` helper scripts.

## Dependencies

Solidity dependencies come through [`aave-helpers`](https://github.com/aave-dao/aave-helpers) as a git submodule. That transitively pulls `aave-address-book`, `aave-v3-origin`, `aave-v4`, `solidity-utils` and `openzeppelin-contracts`, all reachable via [`remappings.txt`](remappings.txt).

```bash
git submodule update --init --recursive
```

### npm — 30-day maturity gate + exact pins

[`.npmrc`](./.npmrc) enforces:

- `min-release-age=30` — installed package versions must have been on the registry for at least 30 days (npm 11+; value is in days).
- `save-exact=true` — installs pin exact versions (no `^` / `~`).
- `engine-strict=false` — engine mismatches warn instead of failing, so installs work on an older Node or npm; `min-release-age` only applies on npm 11, which Node 26 bundles.

All packages in the tree are pinned exactly. Adding a dependency requires waiting out the 30-day maturity gate before the lockfile can resolve.

## Building & testing

```bash
make install        # forge install + npm install
make build          # forge build --sizes — produces ABI artifacts in out/
make test-unit      # forge test, excluding fork tests
make test-fork      # RPC_MAINNET=... make test-fork
make test           # both
```

`make typecheck` typechecks the TypeScript of every workflow and `make test-offchain` runs every offchain unit test; `make test-offchain-<robot>` runs one robot's (`shared` for the shared helpers). A new robot needs no Makefile change. Offchain tests use the cre-sdk's `EvmMock` to stub the EVM client and exercise the workflow handler end-to-end against canned responses; they run on `bun` (must be on `PATH`). Use Bun 1.4: Bun 1.5 fails the workflow compile of `@chainlink/cre-sdk` 1.6.0, which `cre workflow simulate` and `deploy` run.

Generic offchain test helpers (`mockWrite`, `testEvmClient`, `checkUpkeepMock`, `chainSelectorOf`, `encodeCheckUpkeepResult`, `mockLog`, `mockReceipt`, `robotErrorOf`) live in [`workflows/shared/offchain/testing/mocks.ts`](workflows/shared/offchain/testing/mocks.ts) and are reusable from any robot's `workflow.test.ts`.

CI (`.github/workflows/main.yml`) runs the foundry suite (unit + fork tests), and the typecheck and offchain tests of every workflow, on every PR. `secrets.ALCHEMY_API_KEY` must be available to the workflow (typically inherited from the org); CI constructs `RPC_MAINNET` from it for the fork-tests step, which fails hard if the secret is missing. The fork test itself only reads `RPC_MAINNET` — no hardcoded provider.

## Running a workflow

The CRE CLI commands are Makefile targets, the same for every robot. `job` is the robot's folder and `target` a target of its `offchain/workflow.yaml`:

```bash
make cre-simulate job=fee-shares-minter target=devnet-settings
make cre-deploy   job=fee-shares-minter target=production-settings unsigned=1
make cre-activate job=fee-shares-minter target=production-settings   # also cre-pause, cre-delete
```

`unsigned=1`, and always `cre-activate` / `cre-pause` / `cre-delete`, print the transaction for the owner Safe instead of sending it.

## Deploying contracts

Deployments use a foundry-managed keystore account. Create one with `cast wallet import <name>`, set `ACCOUNT_NAME=<name>` in `.env`, then run `make deploy-<robot> env=<Chain>` (e.g. `make deploy-fee-shares-minter env=Mainnet dry=true` to simulate, `make deploy-fee-shares-minter env=Mainnet` to broadcast). The target runs the robot's single `scripts/Deploy*.s.sol`; `env` is any chain with a `DEPLOY_CHAIN_*` entry in the Makefile, and the robot's script reverts on chains it doesn't support. See each robot's README for its chains.

## Adding a new robot

1. Create `workflows/<robot-name>/`.
2. `src/` — pick the base with the table above. A robot the forwarder calls directly inherits `WorkflowsBase` (`import {WorkflowsBase} from 'aave-cre/WorkflowsBase.sol';`), or `GasCappedWorkflowsBase` if it should only act below a gas price, implementing `_onReport` and `_checkUpkeep`. Its `I<RobotName>.sol` interface inherits `IWorkflowsBase` (or `IGasCappedWorkflowsBase`). Owner / guardian, rescue, ERC165 and the automation pause come from the base: don't redeclare them. A robot behind a router inherits `ExecutorBase` instead, implementing `_execute`, and its interface inherits `IExecutorBase`.
3. `tests/` — unit tests (mock dependencies) and a `*Fork*` test (filename `<Robot>.fork.t.sol`, contract name ending in `Fork`). The base contracts are tested in `workflows/shared/tests`, so robot tests only cover the robot's own logic.
4. `scripts/` — a forge deploy script. Stand-alone — robots are NOT part of any v3/v4 deployment / config engine. Take the owner and guardian from `GovernanceOwners.get(block.chainid)`, comment literal arguments such as `address(0)` or `0`, and don't `console.log` what forge already prints.
5. `offchain/` — the CRE workflow. Required files: `main.ts` (entry point), `workflow.ts` (handler + config schema), `workflow.yaml` (CRE workflow settings, with a `workflow-name` unique to this robot), and `config.staging.json` / `config.production.json`. It needs no `package.json` or `tsconfig.json`: the ones at the repo root cover it. See [`workflows/fee-shares-minter/offchain`](workflows/fee-shares-minter/offchain) for a reference shape. A robot whose workflow is only "call `checkUpkeep`, write `performData` to the receiver" needs no logic of its own: its `workflow.ts` is one `createUpkeepWorkflow({idle, done})` call from `upkeep.ts`, and its tests only cover its config. If its `onReport` only accepts the forwarder, set `forwarder` on each network of its config, so the write is estimated as that address. Otherwise build on the shared helpers rather than copying them: `config.ts` for the config schema (import `configSchema` directly; add a `types.ts` only to extend it with `createConfigSchema(networkSchema.extend({...}))`), `network.ts` (`initCronWorkflow`, `createNetworkHandler`) for the per-network wiring, `checkUpkeep.ts` (`shouldSubmit`, `submitReport`) for the probe and the write, `evm.ts` (`read`, `finalizedBlock`) for other view calls, and `constants.ts` for the write quota and schedules. `submitReport` works for a permissionless `onReport`, and for one pinned to the forwarder by passing `{from: forwarder}`; a job behind a router uses `submitRoutedReport` from `router.ts` instead.
6. Add a row to the **Robots** table above with a link to the new folder's README, and a `<robot>-production-settings` target to `workflows/project.yaml`. Makefile targets, CI steps, foundry RPC endpoints and `.env.example` entries are shared: only add a chain there if no robot used it before.
