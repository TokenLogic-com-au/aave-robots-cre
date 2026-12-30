# sGHO Top-Up

CRE job that tops sGHO up to what it owes depositors plus seven days of yield. It funds the gap
four days after the last funding, or earlier if sGHO holds less than two days of yield, from the
Collector through the sGhoSteward funding functions ([gho-origin #68](https://github.com/aave-dao/gho-origin/pull/68)). The GHO goes from
the Collector to sGHO in one transaction; nothing in the job holds it.

The funding functions need `FUNDING_MANAGER_ROLE`, so the job goes through the
[`AutomationRouter`](../automation-router): workflow → forwarder → router → `SGhoTopUpExecutor` →
sGhoSteward. Each piece only trusts the one before it.

## Layout

```
sgho-top-up/
├── src/
│   ├── SGhoTopUpExecutor.sol           # the executor (ExecutorBase) — holds FUNDING_MANAGER_ROLE
│   ├── ISGhoTopUpExecutor.sol          # executor interface
│   └── IsGhoSteward.sol                # the sGHO and sGhoSteward functions the executor uses
├── tests/
│   ├── SGhoTopUpExecutor.t.sol         # unit tests (mocked sGHO, steward and tokens), one through the router
│   ├── SGhoTopUpExecutor.fork.t.sol    # fork tests: live sGHO, GHO, Collector and steward
│   └── helpers/SGhoMocks.sol
├── scripts/
│   └── DeploySGhoTopUpExecutor.s.sol   # stand-alone forge deploy, Ethereum only
└── offchain/                           # CRE workflow — see offchain/README.md
```

## On-chain behavior

The top-up is:

```
owed   = sGHO.totalAssets()
held   = GHO.balanceOf(sGHO)
buffer = owed × targetRate / 10,000 × BUFFER_DAYS / 365
gap    = max(0, owed + buffer − held)
amount = min(gap, steward maximum)
```

`getTopUp()` returns these values, the steward's maximum and last funding, and a `Status`:
`READY`, or the first check that fails, in this order:

1. `PAUSED` — sGHO is paused.
2. `NO_GAP` — `gap` is zero.
3. `FUNDING_DISABLED` — the steward's `getMaxFundingAmount()` is zero.
4. `FUNDING_DELAY` — less than the steward's `MINIMUM_FUNDING_DELAY` (1 day) since its last
   funding, which counts manual fundings too.
5. `NOT_DUE` — less than `FUNDING_INTERVAL` (4 days) since the last funding, and sGHO holds at
   least `MIN_BUFFER_DAYS` (2) of yield.
6. `INSUFFICIENT_FUNDS` — no source covers the whole `amount`. Sources are tried in order:
   the Collector's plain GHO, then `FUNDING_A_TOKEN` (the Collector's balance, capped by the GHO
   the pool holds), then `FUNDING_VAULT` (`maxWithdraw` of the Collector). Sources
   are not combined, since the steward allows one funding a day and each takes a single source.

- `checkUpkeep(checkData) → (needed, payload)` — `checkData` is unused. When `READY`, returns
  `abi.encode(FundingRequest)`: funding type, funding token and amount.
- `execute(payload)` — only from `ROUTER`. Rejects a funding token other than the configured one
  for its type (`InvalidFundingSource`), a paused sGHO (`SGhoPaused`), a gap closed since the
  request (`NoGap`) and a top-up that is not due (`NotDue`). Funds the smaller of the requested amount and the gap recomputed at
  execution, through `fundSGho`, `fundSGhoFromAToken` or `fundSGhoFromVault`.

The router checks the rest before calling `execute`: the forwarder, the route, the workflow id,
name and owner, the chain and the cron slot. A delivery that reverts does not consume its slot,
so a request can arrive late; the gap check at execution makes that safe.

### Worst case

If the workflow is fully hijacked, it can move at most the steward's `getMaxFundingAmount()` a
day, only into sGHO, where it stays as prepaid yield. The amount is also capped at the real gap.

### Configuration

Everything is immutable: `ROUTER`, `STEWARD` (sGHO, GHO and the Collector are read from it),
`BUFFER_DAYS` (7, above `MIN_BUFFER_DAYS` = 2 and at most `MAX_BUFFER_DAYS` = 7), `FUNDING_A_TOKEN` and `FUNDING_VAULT` (zero
disables the source). Changing any of them takes a new executor, granted the role and set on the
route.

To stop the job, revoke `FUNDING_MANAGER_ROLE` from the executor, pause the route on the router
(owner or guardian), or pause the workflow.

## Cadence

The workflow runs every six hours and decides at the last finalized block, about 15 minutes behind
on Ethereum, so a regular funding lands about four days and six hours after the last one.

The steward's maximum is 100,000 GHO per funding. With 205M GHO owed at 4.41% (2026-12-30), a day
of yield is about 24,750 GHO, so by then the gap is about 105,000. A larger gap is funded up to
the maximum and the rest is left for the next funding, which comes early if sGHO drops below two
days of yield. Fundings can then be 30 hours apart (the steward's one-day delay plus the next check),
so the maximum covers up to about 80,000 GHO of yield a day.

## Networks

Ethereum, the only chain with sGHO as of 2026-12-30. Another chain needs its own steward,
executor, route and config entry.

## Prerequisites

As of 2026-12-30:

1. The `AutomationRouter` on Ethereum is not deployed; set `ROUTER` in the deploy script once it
   is.
2. Governance grants the executor `FUNDING_MANAGER_ROLE` on the steward, and sets the route on the router once the workflow is
   registered:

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

The fork test checks `getTopUp` against the formula on live sGHO, the fallback to the aToken
when the Collector's plain GHO falls short, a request delivered through the router with
production metadata, and that top-ups come every four days, or earlier and capped at the steward's maximum
when sGHO runs low.

## Deploying

```bash
make deploy-sgho-top-up env=Mainnet dry=1   # simulate
make deploy-sgho-top-up env=Mainnet         # broadcast + verify
```

The script sets the router, the steward, seven buffer days and the Prime GHO aToken as the fallback source. No
vault: the Collector holds no GHO vault shares. After deploying, paste the executor address
into `receiver` in `offchain/config.production.json`.
