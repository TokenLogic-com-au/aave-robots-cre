# FeeSharesMinter — CRE workflow

Off-chain workflow that drives the [`FeeSharesMinter`](../src/FeeSharesMinter.sol) on-chain robot. On every cron tick, for each configured `(minter, hub, assetId)` target:

1. Call `checkUpkeep(abi.encode(hub, assetId))` on the robot.
2. If `upkeepNeeded === true`, estimate gas for `onReport` (skip on revert).
3. Sign the returned `performData` and call `writeReport(receiver=minter, report)`.

Because `FeeSharesMinter.onReport` is **permissionless**, no `MailboxCRE` intermediary is needed — the report is delivered directly to the robot.

The on-chain ABI is sourced from a checked-in `as const` TypeScript file at [`workflows/shared/offchain/abi/IAaveCREReceiver.ts`](../../shared/offchain/abi/IAaveCREReceiver.ts), generated from the Solidity interface via `npm run generate-abis` at the repo root. The TS code never re-declares ABIs — when the interface changes, regenerate and commit.

## Config schema

```jsonc
{
  "schedule": "*/5 * * * *",
  "evms": [
    {
      "chainName": "ethereum-mainnet",
      "targets": [
        {
          "minter": "0x...", // deployed FeeSharesMinter address
          "hub": "0x...", // Aave V4 Hub to mint on (e.g. CORE_HUB)
          "assetId": 0, // asset id within that Hub
        },
      ],
    },
  ],
}
```

Add one entry to `targets` per `(hub, assetId)` pair you want to monitor. The same workflow handles multiple targets and multiple chains.

## Local commands

From the repo root, whose package covers every workflow:

```bash
make install                          # once
make typecheck
make test-offchain-fee-shares-minter
```

## Simulate / deploy

From the repo root (the targets run the CRE CLI in `workflows/`, where `project.yaml` lives):

```bash
make cre-simulate job=fee-shares-minter target=devnet-settings
make cre-deploy   job=fee-shares-minter target=production-settings
```

## Unsigned transactions (governance / multisig)

`unsigned=1` on `cre-deploy`, and always `cre-activate` / `cre-pause` / `cre-delete`, pass `--unsigned`, which **prints the raw transaction instead of broadcasting it** — nothing is signed or sent on-chain:

```bash
make cre-deploy   job=fee-shares-minter target=production-settings unsigned=1   # upsert (register/update)
make cre-activate job=fee-shares-minter target=production-settings
make cre-pause    job=fee-shares-minter target=production-settings
make cre-delete   job=fee-shares-minter target=production-settings
```

Prerequisites and caveats:

- `--unsigned` requires `<target>.account.workflow-owner-address` in [`project.yaml`](../../project.yaml) — set it to the workflow owner, i.e. the **Aave multisig Safe address**. The CLI computes the `workflowId` from that owner and builds a tx with `to = WorkflowRegistry`.
- The owning Safe is the registry-level workflow owner, so propose the printed transaction (`to = WorkflowRegistry`, the Safe's `data`) directly through the Safe — when it executes, the Safe is `msg.sender` and the registry accepts it.
- The Safe must first be linked once as a workflow owner via `cre account link-key` (with `workflow-owner-address` set to the Safe).
