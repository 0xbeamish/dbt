# VEUR decimals fix — downstream propagation analysis (#4329)

Date: 2026-05-07
Author: Peter (worker bot, dbt + Snowflake)
Status: Investigation complete. No corrective action required.
Closes: #4329

## TL;DR

The VEUR `num_decimals` correction (19 → 9) in `fact_solana_stablecoin_contracts` (PR #4315, merged 2026-05-07) is a **dormant-bug fix**. The stale seed value was never consumed by any downstream model that scales amounts on the Solana pipeline. No targeted `--full-refresh` is required; no propagation timeline applies.

The seed correction is still correctness-positive — it aligns the legacy seed with the actual on-chain decimals (verified via Solana RPC `getTokenSupply` on the mint) and matches the nextgen `protocol_contracts_seed.csv` row. It just had no observable downstream effect on materialized rows because the column was inert.

## Background

VEUR (VNX-Euro on Solana, mint `C4Kkr9NZU3VbyedcgutU6LKmi6MKz81sx6gRmk5pX519`) was added to `models/staging/solana/fact_solana_stablecoin_contracts.sql` on 2026-01-13 with `num_decimals=19` — an invalid value for any SPL token (SPL token decimals are always in `[0, 18]`; the actual VEUR mint decimals on-chain are `9`). PR #4315 corrected the row to `9` and merged 2026-05-07 ~4 months after introduction.

claude[bot] flagged on PR review that downstream incremental models that consumed `num_decimals=19` would retain stale computed values until full-refresh; that concern was filed as #4329 with a request to either run targeted full-refreshes or document the propagation path. This document is the response.

## Propagation paths inventoried

Three SQL files reference `fact_solana_stablecoin_contracts`:

1. `models/staging/solana/fact_solana_stablecoin_transfers.sql` — calls `agg_chain_stablecoin_transfers("solana", contract_address)` macro.
2. `macros/stablecoins/agg_chain_stablecoin_transfers.sql` — the macro that builds `fact_<chain>_stablecoin_transfers` for every chain.
3. `models/metrics/stablecoins/breakdowns/agg_daily_stablecoin_breakdown_with_labels_silver.sql` — only a `-- depends_on:` hint; reads the contract data transitively via `ez_solana_stablecoin_metrics_by_address_with_labels`.

The Solana balance path additionally goes through:

4. `macros/stablecoins/stablecoin_balances.sql` (called from `models/staging/solana/fact_solana_stablecoin_balances.sql`).

## Column-resolution check (the key finding)

For Solana specifically, the macros do **not** read `num_decimals` from `fact_solana_stablecoin_contracts`. The amounts are scaled either by the Flipside source's own chain-side `decimal` column, or are pre-scaled by Flipside. The JOIN to `fact_solana_stablecoin_contracts` exists only to filter rows to stablecoin contracts and to pull `symbol` — `num_decimals` is never selected on the Solana branches.

| Model / macro | Solana branch — relevant expression | Decimals source |
|---|---|---|
| `agg_chain_stablecoin_transfers` CASE 1 (mints into non-premint) | `mint_amount / POW(10, decimal)` | `SOLANA_FLIPSIDE_DEFI.fact_token_mint_actions.decimal` (chain-side, correct = 9 for VEUR) |
| `agg_chain_stablecoin_transfers` CASE 2 (burns into non-premint) | `burn_amount / POW(10, decimal)` | Same as CASE 1 — Flipside source-side `decimal` |
| `agg_chain_stablecoin_transfers` CASE 3 (premint↔non-premint transfers) | `coalesce(amount, 0) as amount` | Pre-scaled by Flipside (`SOLANA_FLIPSIDE.fact_transfers.amount`) — no decimals operation |
| `stablecoin_balances` macro (Solana branch) | `amount as stablecoin_supply_native` from `fact_solana_address_balances_by_token` | Pre-scaled (Flipside chain-side handling of SPL token balances) |

For comparison, EVM-chain branches of `agg_chain_stablecoin_transfers` *do* consume `num_decimals` from the seed via `amount_raw / pow(10, num_decimals)`. That pattern is intentionally absent on the Solana branches because the Flipside Solana sources either expose pre-scaled amounts or carry their own chain-side `decimal` column. The unqualified `decimal` identifier on lines 177, 211 of the macro resolves to `SOLANA_FLIPSIDE_DEFI.fact_token_mint_actions.decimal` (and the analogous burn-actions column), not to anything on `fact_solana_stablecoin_contracts` (whose decimals column is named `num_decimals`, not `decimal`).

## Empirical confirmation against prod

Query against `PC_DBT_DB.PROD.FACT_SOLANA_STABLECOIN_TRANSFERS` for the VEUR contract, partitioned by stale (`block_timestamp < '2026-05-04'`) vs post-fix:

| Period | Row count | SUM(amount) EUR | AVG(amount) EUR | MAX(amount) EUR |
|---|---:|---:|---:|---:|
| Stale (< 2026-05-04) | 1,921,885 | 154,723,437 | 80.51 | 550,000 |
| Post-fix (>= 2026-05-04) | 1,083 | 21,653 | 19.99 | 2,512 |

Split further by case (Incinerator-address mints/burns vs regular transfers) for the stale period:

| Stale slice | Row count | SUM(amount) EUR | AVG(amount) EUR |
|---|---:|---:|---:|
| CASE 1+2 (Incinerator mint/burn) | 646 | 13,763,565 | 21,305.83 |
| CASE 3 (regular transfers) | 1,921,239 | 140,959,872 | 73.37 |

If the seed's `num_decimals=19` had been consumed for any of these rows, the bug would have produced amounts `1e10` times too small (`pow(10, 19) / pow(10, 9) = 1e10`), i.e. fractions of a millionth of a cent per transfer. The observed stale-period averages (~80 EUR per transfer overall, ~21K EUR per Incinerator mint/burn) are normal-sized human-scale amounts, confirming the chain-side `decimal=9` was used all along on every code path.

## Per-consumer impact summary

`fact_solana_stablecoin_transfers` has 18 direct downstream models (Huntress lineage); none of them consume the stale seed `num_decimals` either, since they read `amount` / `transfer_volume` / `inflow` from `fact_solana_stablecoin_transfers` which (as established above) is built using Flipside's correct chain-side decimals.

| Downstream model | Materialization | Affected? |
|---|---|---|
| `agg_stablecoin_transfers_l30d` | table | No |
| `fact_solana_p2p_stablecoin_transfers` | incremental | No |
| `fact_solana_stablecoin_transfers_standard_8d737a18` | iceberg incremental | No |
| `fact_solana_stablecoin_b2b_payments` | incremental | No |
| `fact_holyheld_solana_transfers` | incremental | No |
| `agg_daily_stablecoin_corridors_by_geo` | dbt-only | No |
| `fact_solana_stablecoin_fees` | incremental | No |
| `fact_solana_stablecoin_metrics_all` | incremental | No |
| `solana.prod_raw.ez_stablecoin_transfers` | view | No |
| `fact_stablecoin_mint_redemption_activity_symbol` | incremental | No |
| `fact_tria_solana_transfers` | incremental | No |
| `fact_solana_stablecoin_card_payments` | incremental | No |
| `fact_cypher_solana_transfers` | incremental | No |
| `fact_exodus_transfers` | incremental | No |
| `fact_solcard_transfers` | incremental | No |
| `fact_redotpay_solana_transfers` | incremental | No |
| `fact_solana_stablecoin_metrics_artemis` | incremental | No |
| `fact_solayer_transfers` | incremental | No |

`agg_daily_stablecoin_breakdown_with_labels_silver` (referenced in PR #4315's body and via the `-- depends_on` hint at line 10) reads from per-chain `ez_<chain>_stablecoin_metrics_by_address_with_labels` views. The Solana flow there originates from `fact_solana_stablecoin_balances` (Flipside-pre-scaled) and `fact_solana_stablecoin_transfers` (Flipside-`decimal`-scaled). Neither carries the stale `num_decimals=19` value forward, so the breakdown silver is not affected either.

## Action

- **No `--full-refresh` required** on `fact_solana_stablecoin_transfers` or any downstream cube. The bug never fired.
- **No prod DDL or DML** required from this analysis. PR #4315's seed change alone is sufficient.
- **PR #4315's post-merge test plan note** ("incremental rebuilds self-correct") is technically accurate but happens to be moot here, since there was nothing to correct downstream.

Closes #4329.

## Cross-references

- PR #4315 — `fix(seed): RWA→stablecoin reclass for tether_gold + 3 metadata drifts (#4243 partial, #4246 full)` (merged 2026-05-07)
- Issue #4329 — `[follow-up #4315] VEUR decimals fix — verify/document downstream incremental correction`
- `macros/stablecoins/agg_chain_stablecoin_transfers.sql` — Solana branch (lines 165-289)
- `macros/stablecoins/stablecoin_balances.sql` — Solana branch (lines 25-27)
- `models/staging/solana/fact_solana_stablecoin_contracts.sql` — VEUR row at line 44 (now `num_decimals=9`)
