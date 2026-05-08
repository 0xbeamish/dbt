# Chain Migration Validation Report: Mantle

## Summary

- **Chain:** Mantle (chain_id 5000)
- **Provider:** Dune
- **Chain Type:** OP Stack L2 (settlement on Ethereum); EVM, native token MNT
- **Migration Date:** 2026-04-24
- **Validator:** Claude (Phase H autonomous validation)
- **Reference Chains:** Other Dune-sourced OP-Stack chains; SVM precedent for prod-write test_mode runs
- **Status:** PASS

## Phase H Scope

- Test mode 1-day lookback (`lookback_days: 1`, `test_mode: true`, `only_run_chains: ["mantle"]`).
- Layers exercised: RAW → BRONZE → GOLD (silver layer is deprecated/disabled per medallion optimization).
- Writes landed in prod `BRONZE.MANTLE.*` and `GOLD.MANTLE.*` (user-approved, SVM precedent).
- Linear: ART-7546. Notion page: `34c46f02-65b4-814e-bcd7-dccf48d73ae8`.

## Run Metrics

| Layer | Model | Strategy | Rows | Runtime |
|---|---|---|---|---|
| RAW | `RAW.MANTLE.fact_blocks` | incremental | 66,600 | 9.6s |
| RAW | `RAW.MANTLE.fact_events` | incremental | 152,243 | 10.5s |
| RAW | `RAW.MANTLE.fact_traces` | incremental | 724,604 | 14.1s |
| RAW | `RAW.MANTLE.fact_transactions` | incremental | 125,644 | 10.6s |
| BRONZE | `BRONZE.MANTLE.fact_blocks` | incremental | 66,600 | 6.9s |
| BRONZE | `BRONZE.MANTLE.fact_events` | incremental | 152,243 | 8.9s |
| BRONZE | `BRONZE.MANTLE.fact_traces` | incremental | 724,604 | 10.5s |
| BRONZE | `BRONZE.MANTLE.fact_transactions` | incremental | 125,644 | 10.3s |
| SILVER | `silver_mantle_*` | DEPRECATED | n/a | skipped (`enabled=false`) |
| GOLD | `GOLD.MANTLE.fact_blocks` | view | passthrough | 1.2s |
| GOLD | `GOLD.MANTLE.fact_events` | view | passthrough | 1.1s |
| GOLD | `GOLD.MANTLE.fact_traces` | view | passthrough | 1.2s |
| GOLD | `GOLD.MANTLE.fact_transactions` | view | passthrough | 1.1s |

**Total wall-clock for the chain:** ~60s on dev profile (no warehouse override required; `NEXTGEN_EVM_SMALL`/default sufficed for 1-day window).

Lookback window covered: `block_timestamp >= 2026-04-26 00:00:02` through `2026-04-27 12:59:58` (~1.5 days of data).

## Parity (1-day, `block_timestamp` between `CURRENT_DATE-1` and `CURRENT_DATE`)

### Events — exact parity

| Metric | Legacy `PC_DBT_DB.PROD.FACT_MANTLE_EVENTS` | Nextgen `GOLD.MANTLE.FACT_EVENTS` | Δ | % |
|---|---:|---:|---:|---:|
| events | 85,677 | 85,677 | 0 | 0.0000% |

### Transactions — legacy comparator unavailable

| Metric | Legacy | Nextgen | Notes |
|---|---:|---:|---|
| `FACT_MANTLE_TRANSACTIONS_V2` | 33,570 | 78,453 | V2 is **labeled-only** (joins to address labels) — not a raw txn fact. Lower count is expected. |
| `FACT_MANTLE_TXNS` | n/a (last update 2024-11-06) | 78,453 (2026-04-26) | Daily aggregate is stale; cannot serve as comparator. |

No raw-equivalent legacy fact table exists for Mantle transactions. Nextgen `GOLD.MANTLE.FACT_TRANSACTIONS` is the new source of truth for unfiltered chain txns. Events parity is the load-bearing signal for this validation; transactions row count alignment will be verified post-cutover when downstream metrics rebuild against nextgen.

### Stablecoin volume (legacy baseline only)

```
date         vol             row_cnt
2026-04-24   579,720,131.38  537,577
2026-04-25   605,616,046.37  537,540
2026-04-26   591,029,434.31  537,539
```

Source: `PC_DBT_DB.PROD.AGG_DAILY_STABLECOIN_BREAKDOWN_WITH_LABELS`. Per Phase H scope, stablecoin volume parity is deferred until Mantle is enabled in `evm_chains_config()` and `fact_evm_token_transfers` is built — that pipeline is downstream of per-chain Gold and outside the scope of this validation.

## Notable Design Points

### `additional_chain_metadata` packing (1-day sample, n=125,644)

| JSON path | Populated rows | % populated |
|---|---:|---:|
| `chain_specific_fees.priority_fee_per_gas` | 32,020 | 25.5% |
| `l1_settlement_data.l1_fee` | 59,040 | 47.0% |
| `l1_settlement_data.l1_block_number` | 0 | 0.0% |

OP-Stack L1 fee fields are partially populated — `l1_fee` covers ~half of recent txns (the EIP-1559 cohort that exposes it via the Dune source), while `l1_block_number` is not surfaced by the Mantle Dune dataset and lands as NULL. Schema is intact and matches the OP-Stack precedent (Ink) — values are bound by upstream availability, not by nextgen extraction logic.

### uint256 / precise value path

`GOLD.MANTLE.FACT_TRANSACTIONS` exposes `VALUE_PRECISE_RAW` (TEXT) for full-precision uint256 alongside `VALUE` (FLOAT) for compatibility. Both are 100% populated on the 1-day sample. `GAS_PRICE` is populated on 47% of rows (legacy txns only); EIP-1559 type-2 txns expose `MAX_FEE_PER_GAS` / `MAX_PRIORITY_FEE_PER_GAS` instead — standard EVM behaviour.

### `dim_chains` row

`GOLD.CHAINS_METADATA.CHAINS` now includes `mantle / evm` after the seed update. `chains_seed` reload inserted 53 chain rows; bronze/silver/gold dim chain models built clean.

### Layer architecture

Mantle follows the post-optimization medallion: RAW → BRONZE (incremental tables) → GOLD (views over BRONZE). Silver is deprecated for blocks/events/traces/transactions. SQL files are committed but configured `enabled=false`, preserving the layout for future use.

## Verdict

PASS. Events row count is in 100.0000% parity with legacy for the 1-day window. Transactions cannot be parity-checked against legacy because no equivalent raw legacy table exists (V2 is labeled-only; TXNS is stale aggregate). All 12 Mantle models built cleanly in test mode, additional_chain_metadata schema is correct, and the chain is ready to be enabled in `evm_chains_config()` for the unified `fact_evm_*` rollout.
