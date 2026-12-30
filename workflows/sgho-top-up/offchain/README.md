# sGHO Top-Up — CRE workflow

Off-chain CRE workflow driving [`SGhoTopUpExecutor`](../src/SGhoTopUpExecutor.sol) through the
[`AutomationRouter`](../../automation-router). Every six hours it:

1. Reads the last finalized block.
2. At that block, reads the executor's `getTopUp()` and logs the amount and the source. If the
   amount is zero, no top-up is due: it checks the state of sGHO and the steward (see
   [Alerts](#alerts)) and stops.
3. Fails the run if a top-up is due and no Collector source covers it, so that it is noticed.
4. Sends a report with an empty payload through the router with the shared `submitRoutedReport`,
   with `routeId = keccak256("sgho-top-up")` and the trigger's cron slot. It reads the router from
   the executor and the forwarder and chain selector from the router, signs the router report and
   estimates `onReport` as the forwarder with the signed report's own metadata. A workflow the
   route doesn't expect fails the estimate, so nothing is written and the run fails.

The read in step 2 only avoids a failed run on a tick with nothing to fund. The executor computes
the amount and the source again when the router calls it, so the amount funded can differ slightly
from the one logged.

## Alerts

| Condition                                                        | Result                |
| ---------------------------------------------------------------- | --------------------- |
| A top-up is due and no Collector source covers it                | the run fails         |
| sGHO is paused                                                   | the run fails         |
| The steward's maximum is zero                                    | the run fails         |
| sGHO holds less than the min buffer days, in the steward's delay | `WARNING` in the logs |
| The steward's maximum is below the buffer days of yield          | `WARNING` in the logs |

All but the first are checked only when no top-up is due, to stay within the 15 reads CRE allows
per execution. As of 2026-12-30 the steward's maximum is 100,000 GHO and seven days of yield are
about 173,000, so the last warning shows on every one of those runs until the maximum is raised.

## Files

| File                     | Purpose                                                             |
| ------------------------ | ------------------------------------------------------------------- |
| `main.ts`                | Entry point — builds the runner from the config in `workflow.yaml`. |
| `workflow.ts`            | `initWorkflow` (one handler per network) + `runForNetwork`.         |
| `config.production.json` | Six-hour schedule and the executor on Ethereum.                     |
| `workflow.test.ts`       | `bun test` unit suite (mocked cre-sdk EVM client).                  |

`receiver` in the config is the `SGhoTopUpExecutor`, filled in once it is deployed; until then
the network registers no trigger.

## Simulate / deploy

```bash
# from the repo root
make cre-simulate job=sgho-top-up target=sgho-top-up-production-settings

# unsigned=1 prints the tx for the owner Safe to propose (does not broadcast)
make cre-deploy   job=sgho-top-up target=sgho-top-up-production-settings unsigned=1
make cre-activate job=sgho-top-up target=sgho-top-up-production-settings
```

## Test

```bash
make test-offchain-sgho-top-up && make typecheck
```
