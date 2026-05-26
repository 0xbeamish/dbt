# Nextgen Stellar

6 RAW tables (views over SDF Hubble) → 6 BRONZE tables (incremental) → 6 GOLD views → replicated to Snowflake → new metric models rebuilt on top.

## Deployment target

Materializes to `artemis-bigquery.internal_us_*` via the `bigquery_us_dbt_assets_artemis` Dagster lane (Stellar models are untagged).

### Deprecated `bitcoin-data-374615.PROD_INTERNAL_US_*_stellar` — drop after merge

```bash
bq --project_id=bitcoin-data-374615 rm -r -d -f PROD_INTERNAL_US_raw_stellar
bq --project_id=bitcoin-data-374615 rm -r -d -f PROD_INTERNAL_US_bronze_stellar
bq --project_id=bitcoin-data-374615 rm -r -d -f PROD_INTERNAL_US_gold_stellar
```



Stellar's data model is richer than EVM's because Stellar treats operations as a first-class concept distinct from transactions, plus SDF maintains pre-computed marts (`token_transfers`, `account_balances__daily_agg`) we can read directly instead of event-sourcing.

```
TRANSACTION (signed envelope, account-initiated)
    └── OPERATIONS (1-100 typed actions per tx — payment, path_payment,
                    manage_offer, change_trust, invoke_host_function, ...)
```

EVM lumps these into a single `transaction` row. Stellar keeps the operation layer separate, which is why we model it explicitly.

## Table inventory

| RAW table | What it holds | Metrics it powers |
|---|---|---|
| `raw_stellar_token_transfers` | Pre-decoded classic + Soroban token movements (SDF mart `hubble-261722.sdf_marts.token_transfers`). One row per (tx, op, from, to, asset, amount). `is_soroban` flag unifies classic + Soroban. | **Stablecoin volume** (USDC, EURC, USDGLO, BENJI, PYUSD, USDY, GYEN), `ez_stablecoin_transfers`, top-token transfer charts, P2P metrics. **THE most important table.** |
| `raw_stellar_balances` | Per-(day, account, asset) end-of-day balance snapshot (`crypto_stellar_dbt.account_balances__daily_agg`). 4 components: trustline + offer + liquidity_pool + contract. | **Stablecoin holders dashboards** (`ez_stellar_stablecoin_metrics_by_address_with_labels`), per-address breakdown, TVL-by-holder, top-holders leaderboards. Replaces the 511M-row legacy event-sourced `fact_stellar_address_balances`. |
| `raw_stellar_transactions` | Top-level signed transactions, one row per submitted tx. Includes Soroban fee accounting columns (`resource_fee`, `inclusion_fee_charged`, etc.). | **DAU** (distinct `account`), **classic vs Soroban txn counts**, **daily fees** (`SUM(fee_charged)`), success rate. Powers chain-level fields of `ez_stellar_metrics`. |
| `raw_stellar_operations` | Per-transaction operations. A tx contains 1-100 typed operations (payment, path_payment_*, manage_*_offer, change_trust, set_options, invoke_host_function, …). `details_json` carries the op-type-specific payload. | **Per-app activity** (which contracts called), **op-type breakdowns** (DEX trades, trust-line changes, claimable balances, Soroban host-fn invocations), **active addresses** (more granular than `transactions`). Powers `ez_stellar_metrics_by_application_v2` / `_by_category_v2` / `_by_subcategory`. |
| `raw_stellar_ledgers` | Chain-head primitive, one row per closed ledger (~5 sec cadence). Carries `total_coins`, `fee_pool`, `protocol_version`, ledger-level counts. | **Chain liveness** (`ledgers_closed`), protocol-version + base_fee history, XLM total-supply context. Tiny — ~17k rows/day. |
| `raw_stellar_contract_events` | Soroban contract events only. Classic Stellar has no event log. Topics + data are raw JSON; Bronze flattens `topics_decoded[0..3]` into `topic_0..3`. | **Soroban DEX activity** (Blend, Phoenix DEX, StellarSwap), **active_contracts** (distinct `contract_id` per day), eventual `ez_stellar_soroban_metrics`. Forward-looking — Soroban is ~1.5% of historical activity, growing. |

## Known coverage gaps (2026-05-20 audit)

| Gap | Owner |
|---|---|
| BENJI / gBENJI on Stellar — no CG price row for the Stellar issuance | CG-mapping ticket |
| `token_asset_class` NULL for ~96% of transfers — stablecoin-only at v1 | Expand `protocol_contracts_seed` on demand |
| Address labels near-empty (~21 / 10.87M) on `vw_token_transfers_labeled` | Nextgen `dim_address_labels` rollout |

## What we cut from v1

Two SDF sources are AVAILABLE but not pulled into nextgen because no current metric needs them:

- **`history_effects`** — finer-grained state-change records per operation (e.g., a `payment` op produces `account_credited` + `account_debited` effects). Useful for audit / reconciliation tooling, which v1 doesn't have. SDF's `account_balances__daily_agg` is already a netted balance so we don't need to event-source from credit/debit effects. Add `raw_stellar_effects` later when an audit tool actually wants it.
- **`accounts`** — SCD2 account snapshot (XLM balance, signer config, home_domain, sequence). Useful as a `dim_stellar_accounts` source, but the dim itself is only needed for account-level metrics we don't currently expose (signer-config breakdowns, muxed-account resolution). Add when needed.

## Cost profile (Layer 1 only — Bronze daily incrementals)

| Table | Bronze 3-day scan | Annual |
|---|---|---|
| token_transfers | ~5.6 GB | ~$13 |
| balances | ~27 GB UPPER_BOUND (actual ~8 GB) | ~$18 |
| transactions | ~438 MB | ~$1 |
| operations | ~2.1 GB | ~$5 |
| ledgers | ~1.4 MB | <$1 |
| contract_events | ~5.9 GB | ~$13 |
| **Total** | **~41 GB/day** | **~$50/yr** |

Plus zero-cost RAW (views), `maximum_bytes_billed` ceilings on every Bronze (10–32 GB), `require_partition_filter=true` so downstream callers can't accidentally trigger full scans.

## Layer 2 metrics (rebuilt in Snowflake from replicated GOLD)

Slice 5 will rebuild the metric set in `nextgen_dbt/models/metrics/stellar/`, sourcing the replicated GOLD facts. No legacy `ez_stellar_metrics*` carry-forward.

| Metric | Built from |
|---|---|
| `agg_stellar_daily_metrics` (DAU, txns, fees, ledgers_closed, active_contracts, new_users, WAU/MAU) | `fact_stellar_transactions` + `fact_stellar_operations` + `fact_stellar_ledgers` + `fact_stellar_contract_events` |
| `agg_stellar_daily_metrics_by_application` / `_by_category` / `_by_contract` / `_by_subcategory` | `fact_stellar_operations` + `dim_stellar_contracts` |
| `ez_stellar_stablecoin_transfers` (replaces legacy) | `fact_stellar_token_transfers` + stablecoin seed |
| Stablecoin holders + labels | `fact_stellar_balances` + `dim_stellar_addresses` + `gold_address_labels` |
| Stablecoin TVL | DeFiLlama API (separate Dagster asset, lands in Snowflake natively) |
