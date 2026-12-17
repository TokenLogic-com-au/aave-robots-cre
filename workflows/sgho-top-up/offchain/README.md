# sGHO Top-Up — CRE workflow

Off-chain CRE workflow driving [`SGhoTopUpReceiver`](../src/SGhoTopUpReceiver.sol). Every hour
it:

1. Reads the last finalized block.
2. At that block, reads `getTopUp()` and logs what sGHO owes and holds, the rate, the buffer,
   the top-up and the status. Stops unless the status is `READY`.
3. At the same block, calls `checkUpkeep` with the cron slot's scheduled time, which returns
   the report.
4. Reads the receiver's forwarder and writes the report with the shared `submitReport`, which
   first estimates `onReport` as the forwarder with the signed report's own metadata. A
   workflow id or owner the receiver doesn't expect fails the estimate, so nothing is written.

Every run logs the receiver's status, so a skip that needs a human (`PAUSED`,
`ABOVE_MAX_FUNDING`, `INSUFFICIENT_FUNDS`) shows in the logs.

## Files

| File                     | Purpose                                                             |
| ------------------------ | ------------------------------------------------------------------- |
| `main.ts`                | Entry point — builds the runner from the config in `workflow.yaml`. |
| `workflow.ts`            | `initWorkflow` (one handler per network) + `runForNetwork`.         |
| `config.production.json` | Hourly schedule and the receiver on Ethereum.                       |
| `workflow.test.ts`       | `bun test` unit suite (mocked cre-sdk EVM client).                  |

`receiver` is filled in after the `SGhoTopUpReceiver` is deployed; until then the network
registers no trigger.

## Simulate / deploy

```bash
# from workflows/ (the directory with project.yaml)
cre workflow simulate ./sgho-top-up/offchain --target=sgho-top-up-production-settings --non-interactive --trigger-index=0

# --unsigned prints the tx for the owner Safe to propose (does not broadcast)
cre workflow deploy   ./sgho-top-up/offchain --target=sgho-top-up-production-settings --unsigned
cre workflow activate ./sgho-top-up/offchain --target=sgho-top-up-production-settings --unsigned --yes
```

Or via the `package.json` scripts (`npm run simulate`, `npm run deploy:unsigned`, ...).

## Test

```bash
make test-offchain-sgho-top-up && make typecheck-sgho-top-up
```
