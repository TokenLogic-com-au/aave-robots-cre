# sGHO Top-Up

CRE job that tops sGHO up to what it owes depositors plus seven days of yield. It funds the gap
four days after the last funding, or earlier if sGHO holds less than two days of yield, from the
Collector through the sGhoSteward funding functions
([gho-origin #68](https://github.com/aave-dao/gho-origin/pull/68)). The GHO goes from the Collector
to sGHO in one transaction; nothing in the job holds it.

The funding functions need `FUNDING_MANAGER_ROLE`, so the job goes through the
[`AutomationRouter`](../automation-router): workflow → forwarder → router → `SGhoTopUpExecutor` →
sGhoSteward. Each piece only trusts the one before it.

## Layout

```
sgho-top-up/
├── src/
│   ├── SGhoTopUpExecutor.sol           # the executor (ExecutorBase) — holds FUNDING_MANAGER_ROLE
│   ├── ISGhoTopUpExecutor.sol          # executor interface
│   ├── IsGho.sol                       # the sGHO views the executor uses
│   └── IsGhoSteward.sol                # the sGhoSteward functions the executor uses
├── tests/
│   ├── SGhoTopUpExecutor.t.sol         # unit tests (mocked sGHO, steward, pool and tokens)
│   ├── SGhoTopUpExecutor.fork.t.sol    # fork tests: live sGHO, GHO, Collector and steward
│   └── mocks/SGhoMocks.sol
├── scripts/
│   └── DeploySGhoTopUpExecutor.s.sol   # stand-alone forge deploy, Ethereum only
└── offchain/                           # CRE workflow — see offchain/README.md
```

## On-chain behavior

The top-up is:

```
owed   = sGHO.totalAssets()
held   = GHO.balanceOf(sGHO)
buffer = owed × targetRate / 10,000 × buffer days / 365
gap    = max(0, owed + buffer − held)
amount = min(gap, steward maximum)
```

`getTopUp()` returns the `amount` and the address of the source. The amount is zero when
no top-up is due:

- sGHO is paused;
- `gap` is zero;
- the steward's `getMaxFundingAmount()` is zero;
- less than the steward's `MINIMUM_FUNDING_DELAY` (1 day) has passed since its last funding,
  which counts manual fundings too;
- less than the funding interval (4 days) has passed since the last funding and sGHO holds at
  least the min buffer days (2) of yield.

The source is the first that covers the whole `amount` above its floor: the Collector's plain GHO,
then `FUNDING_A_TOKEN` (the Collector's balance, capped by the GHO its pool has available, and
skipped while GHO is paused in the pool), then `FUNDING_VAULT` (`maxWithdraw` of the Collector).
Sources are not combined, since the steward allows one funding a day and each takes a single source.
If a top-up is due and no source covers it, the amount is returned with a zero source.

`execute(payload)`, only from `ROUTER`, ignores the payload: it computes the top-up again and
funds it through `fundSGho`, `fundSGhoFromAToken` or `fundSGhoFromVault`. It reverts with
`NoTopUpDue` if the amount is zero and `InsufficientFunds` if no source covers it. The workflow
therefore only decides when to try; the amount and the source are always the executor's.

The router checks the rest before calling `execute`: the forwarder, the route, the workflow id,
name and owner, the chain and the cron slot. A delivery that reverts does not consume its slot,
so a report can arrive late; the top-up is computed at execution, which makes that safe.

### Worst case

The workflow chooses nothing: a fully hijacked workflow can only trigger the top-up the executor
computes, which reverts unless one is due. Each top-up is at most the steward's
`getMaxFundingAmount()`, at most once a day, only into sGHO, and never more than the gap.

### Configuration

The owner, Aave governance, can change when and how much the job funds, and what it leaves in the
Collector:

| Setter               | Initial value     | Bounds                                       |
| -------------------- | ----------------- | -------------------------------------------- |
| `setBufferDays`      | 7                 | above the min buffer days, at most 7         |
| `setMinBufferDays`   | 2                 | at least 1, below the buffer days            |
| `setFundingInterval` | 4 days            | between 1 day and 7 days, both included      |
| `setCollectorFloor`  | 0 for each source | any amount, for GHO, the aToken or the vault |

Each one emits an event and reverts if the value is out of bounds or already set. None of them
can send GHO anywhere but sGHO or go over the steward's limits.

The rest is immutable: `ROUTER`, `STEWARD` (sGHO, GHO and the Collector are read from it),
`FUNDING_A_TOKEN` and `FUNDING_VAULT` (both required: the constructor checks that the aToken is the
GHO aToken of its pool and that the vault is a GHO vault other than sGHO). Changing any of them
takes a new executor, granted the role and set on the route.

To stop the job, revoke `FUNDING_MANAGER_ROLE` from the executor, pause the route on the router
(owner or guardian), or pause the workflow.

## Cadence

The workflow runs every six hours and decides at the last finalized block, about 15 minutes behind
on Ethereum, so a regular funding lands about four days and six hours after the last one.

The steward's maximum is 100,000 GHO per funding. With 205M GHO owed at 4.41% (2026-12-30), a day
of yield is about 24,750 GHO, so by then the gap is about 105,000. A larger gap is funded up to
the maximum and the rest is left for the next funding, which comes early if sGHO drops below two
days of yield. At this size nearly every funding is capped, so sGHO holds between about two and
six days of yield and does not get back to seven.

Early fundings can be 30 hours apart (the steward's one-day delay plus the next check), so the
maximum covers up to about 80,000 GHO of yield a day.

## Networks

Ethereum, the only chain with sGHO as of 2026-12-30. Another chain needs its own steward,
executor, route and config entry.

## Prerequisites

As of 2026-12-30:

1. The `AutomationRouter` on Ethereum is not deployed; set `ROUTER` in the deploy script once it
   is.
2. Governance grants the executor `FUNDING_MANAGER_ROLE` on the steward, and sets the route on the
   router once the workflow is registered.
3. Governance sets the floors of the Collector with `setCollectorFloor`. The treasury rule for GHO is
   the larger of 70,000 GHO and the Umbrella rewards allowance (about 38,000 GHO) plus 1,000, so
   70,000 today.

The route:

| `setRoute` argument | Value                                                                        |
| ------------------- | ---------------------------------------------------------------------------- |
| `routeId`           | `keccak256("sgho-top-up")`                                                   |
| `workflowId`        | the id `cre workflow deploy` prints                                          |
| `workflowOwner`     | `0x73494691C9B28b91A0b4C9dF213c1893fddA3a3B` (the CRE workflow Safe)         |
| `workflowName`      | `0x38643432353231613932` (`"8d42521a92"`, from the hex `sha256` of the name) |
| `executor`          | the `SGhoTopUpExecutor`                                                      |
| `maxReportAge`      | `3600` (one hour)                                                            |

## Testing

```bash
# from repo root
forge test --match-path 'workflows/sgho-top-up/tests/*.t.sol' --no-match-contract 'Fork' -vvv   # unit
RPC_MAINNET=... forge test --match-path 'workflows/sgho-top-up/tests/*.fork.t.sol' -vvv        # fork
make test-offchain-sgho-top-up                                                                  # CRE workflow (bun)
```

The fork test checks `getTopUp` against the formula on live sGHO, the fallback to the aToken when
the Collector's plain GHO falls short, a report delivered through the router with production
metadata, that the vault of Aave V4 covers a top-up once the Collector holds shares, also while GHO
is paused in Aave V3, that the floor of the Collector is respected, and that top-ups come every four
days, or earlier and capped at the steward's maximum when sGHO runs low.

## Deploying

```bash
make deploy-sgho-top-up env=Mainnet dry=1   # simulate
make deploy-sgho-top-up env=Mainnet         # broadcast + verify
```

The script sets the router, the steward, the initial values above, the governance executor as
owner, the Prime GHO aToken as the first
fallback source and the GHO TokenizationSpoke of Aave V4 as the second. The Collector holds no
shares of that vault yet, so it is skipped until it does. After deploying, paste the executor
address into `receiver` in `offchain/config.production.json`.
