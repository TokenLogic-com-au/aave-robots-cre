# FeeSharesMinter — CRE workflow

Off-chain workflow that drives the [`FeeSharesMinter`](../src/FeeSharesMinter.sol) on-chain robot. On every cron tick, for each network with a `minter` and each Aave v4 hub of that network:

1. Read the hub's asset count.
2. Call `checkUpkeep` on the robot with every `(hub, assetId)` pair of the hub. It returns the pairs that can be minted now.
3. If there are any, sign the returned `performData`, estimate gas for `onReport` and call `writeReport(receiver=minter, report)`: one transaction mints them all. A revert in the estimate, or an estimate above the write gas quota, fails the run.
4. Read the receipt and log each `MintFeeShares` event.

Because `FeeSharesMinter.onReport` is **permissionless**, no `MailboxCRE` intermediary is needed — the report is delivered directly to the robot.

The on-chain ABIs come from the small hand-written files in [`workflows/shared/offchain/abi/`](../../shared/offchain/abi), which hold only the signatures the workflows use. `npm run check-abis` at the repo root checks them against the Solidity build — when an interface changes, update the signature there.

## Config schema

```jsonc
{
  "schedule": "0 11 * * *",
  "evms": [
    {
      "chainName": "ethereum-mainnet",
      "isTestnet": false,
      "minter": "0x...", // deployed FeeSharesMinter; while empty the network registers no trigger
    },
  ],
}
```

Hubs and assets are not configured here. The hubs of a network come from the address book, through `hubsFor` in [`shared/offchain/addresses.ts`](../../shared/offchain/addresses.ts) (the three Ethereum v4 hubs today), with one cron trigger per hub; the assets are every asset id of the hub. Which of them mint is decided on-chain, by the thresholds set on the minter.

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
