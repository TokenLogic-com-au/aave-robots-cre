# sGHO Top-Up

CRE robot that keeps sGHO holding what it owes depositors plus two days of yield. When sGHO
holds less, the robot funds exactly the gap from the Collector, through the sGhoSteward
funding functions ([gho-origin #68](https://github.com/aave-dao/gho-origin/pull/68)). The GHO
goes from the Collector to sGHO in one transaction; the robot never holds it.

## Layout

```
sgho-top-up/
├── src/
│   ├── SGhoTopUpReceiver.sol           # the robot — inherits WorkflowsBase, permissioned onReport
│   ├── ISGhoTopUpReceiver.sol          # robot interface
│   └── IsGhoSteward.sol                # the sGHO and sGhoSteward functions the robot uses
├── tests/
│   ├── SGhoTopUpReceiver.t.sol         # unit tests (mocked sGHO, steward and tokens)
│   ├── SGhoTopUpReceiver.fork.t.sol    # fork tests: live sGHO, GHO and Collector, mocked steward
│   └── helpers/SGhoMocks.sol
├── scripts/
│   └── DeploySGhoTopUpReceiver.s.sol   # stand-alone forge deploy, Ethereum only
└── offchain/                           # CRE workflow — see offchain/README.md
```

## On-chain behavior

`SGhoTopUpReceiver` inherits [`WorkflowsBase`](../shared/src/WorkflowsBase.sol) and holds
`FUNDING_MANAGER_ROLE` on the steward. The top-up is:

```
owed   = sGHO.totalAssets()
held   = GHO.balanceOf(sGHO)
buffer = owed × targetRate / 10,000 × bufferDays / 365
amount = max(0, owed + buffer − held)
```

`getTopUp()` returns these values and a `Status`: `READY`, or the first check that fails, in
this order:

1. `PAUSED` — sGHO is paused.
2. `NO_GAP` — `amount` is not above `minTopUpAmount` (0).
3. `FUNDING_DELAY` — less than the steward's `MINIMUM_FUNDING_DELAY` (1 day) since its last
   funding, which counts manual fundings too.
4. `ABOVE_MAX_FUNDING` — `amount` is above the steward's `getMaxFundingAmount()`.
5. `INSUFFICIENT_FUNDS` — no source covers the whole `amount`. Sources are tried in order:
   the Collector's plain GHO, then `fundingAToken` (the Collector's balance, capped by the GHO
   the pool holds), then `fundingVault` (`maxWithdraw` of the Collector). No splitting and no
   partial top-ups, since the steward allows one funding a day.

- `checkUpkeep(checkData) → (needed, report)` — `checkData` is `abi.encode(uint40 slotTimestamp)`,
  the cron slot of the run. When `READY` and the slot is newer than the last accepted one,
  returns `abi.encode(FundingReport)`: chain selector, slot, funding type, funding token and
  amount.
- `onReport(metadata, report)` — only from `FORWARDER`, with `expectedWorkflowId` and
  `expectedAuthor` (the workflow owner) in the metadata. Rejects a report for another chain
  (`InvalidChainSelector`), a slot not newer than the last accepted one (`StaleReport`), a
  funding token other than the configured one for its type (`InvalidFundingSource`), a paused
  sGHO (`SGhoPaused`) and a gap closed since the report (`NoGap`). Funds the smaller of the
  report's amount and the gap recomputed at execution, through `fundSGho`,
  `fundSGhoFromAToken` or `fundSGhoFromVault`.

### Why permissioned

`onReport` moves Collector funds, and the forwarder delivers the reports of every CRE workflow,
so the workflow id and owner keep it to ours. Even a wrong report cannot overfund: the amount
is capped at the gap at execution, and the steward allows one funding a day, up to
`getMaxFundingAmount()`, always to sGHO.

### State

- `expectedWorkflowId` — no report is accepted until it is set. Owner only.
- `expectedAuthor` — the Safe owning the workflow. Owner only.
- `bufferDays` (up to `MAX_BUFFER_DAYS`, 7), `minTopUpAmount`, `fundingAToken` and
  `fundingVault` (zero disables the source). Owner only.
- `lastSlotTimestamp` — cron slot of the last accepted report.
- The global automation switch from `WorkflowsBase`: `disableAutomation()` (owner or guardian)
  makes `checkUpkeep` report no upkeep and `onReport` revert, `enableAutomation()` (owner)
  resumes.

The owner is the level-1 governance executor, so each setter needs an AIP. The workflow id
changes whenever the workflow is redeployed with new code or config.

To stop the robot, revoke `FUNDING_MANAGER_ROLE` from the receiver, disable automation, or
pause the workflow. The contract never holds tokens; the owner can still rescue anything sent
to it by mistake through the base's `Rescuable`.

## Cadence

The workflow runs hourly and decides at the last finalized block, about 15 minutes behind on
Ethereum. The run 24 hours after a funding still sees less than a day since it, so fundings
land about every 25 hours. The two-day buffer covers it.

## Networks

Ethereum, the only chain with sGHO as of 2026-12-16. Another chain needs its own steward,
receiver and config entry.

## Prerequisites

As of 2026-12-16:

1. The steward with funding is not deployed. `GhoEthereum.SGHO_STEWARD` in the pinned address
   book is the previous one, without funding, so the deploy script reverts until it points at
   the new steward.
2. Governance grants the steward `FUNDS_ADMIN_ROLE` on the Collector and `FUNDING_MANAGER_ROLE`
   on the steward to the receiver, and sets `expectedWorkflowId` on the receiver once the
   workflow is registered.

## Testing

```bash
# from repo root
forge test --match-path 'workflows/sgho-top-up/tests/*.t.sol' --no-match-contract 'Fork' -vvv   # unit
RPC_MAINNET=... forge test --match-path 'workflows/sgho-top-up/tests/*.fork.t.sol' -vvv        # fork
make test-offchain-sgho-top-up                                                                  # CRE workflow (bun)
```

The fork test checks `getTopUp` against the formula on live sGHO, the fallback to the aToken
when the Collector's plain GHO falls short, and that a funded top-up closes the gap and a day
later reopens it by about a day of yield.

## Deploying

```bash
make deploy-sgho-top-up env=Mainnet dry=1   # simulate
make deploy-sgho-top-up env=Mainnet         # broadcast + verify
```

The script takes owner (level-1 governance executor) and guardian (governance guardian) from
the shared `GovernanceOwners`, and sets the Ethereum forwarder, the workflow owner Safe, two
buffer days and the Prime GHO aToken as the fallback source. No vault: the Collector holds no
GHO vault shares. After deploying, paste the address into `receiver` in
`offchain/config.production.json`.
