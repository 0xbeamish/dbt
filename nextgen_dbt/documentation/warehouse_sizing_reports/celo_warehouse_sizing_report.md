# Warehouse Sizing Analysis: Celo

**Provider:** Goldsky
**Fact Types:** blocks, events, transactions, traces
**Date:** 2026-03-08

## Source Row Counts

| Fact Type | Source Table | Row Count |
|-----------|-------------|-----------|
| traces | `LANDING_DATABASE.PROD_LANDING.RAW_CELO_TRACES_PARQUET` | 23.0B |
| events | `LANDING_DATABASE.PROD_LANDING.RAW_CELO_LOGS_PARQUET` | 6.0B |
| transactions | `LANDING_DATABASE.PROD_LANDING.RAW_CELO_TRANSACTIONS_PARQUET` | 1.2B |
| blocks | `LANDING_DATABASE.PROD_LANDING.RAW_CELO_BLOCKS_PARQUET` | 66.6M |

## Current Warehouse Sizing (no model changes)

| Fact Type | Source Rows | Warehouse (incr/burst) | cluster_by |
|-----------|-------------|----------------------|------------|
| traces | 23.0B | LARGE/3XL | block_date (Gold only) |
| events | 6.0B | SMALL/XL | block_date (Gold only) |
| transactions | 1.2B | SMALL/XL | block_date (Gold only) |
| blocks | 66.6M | SMALL/XL | block_date (Gold only) |

All models show perfect alignment between `snowflake_warehouse` and prehook first arg across all layers.

## Spillage Analysis (Full-Refresh Performance)

Recent CTAS queries from Snowflake `account_usage.query_history`:

| Model | Warehouse | Size | Elapsed | TB Scanned | TB Spilled (Local) | Status |
|-------|-----------|------|---------|-----------|-------------------|--------|
| gold_celo_traces | NEXTGEN_CELO_2XL | 2X-Large | 3432s | 1.22 | 15.49 | SUCCESS |
| silver_celo_traces | NEXTGEN_CELO_2XL | 2X-Large | 4183s | 1.51 | 17.64 | SUCCESS |
| bronze_celo_traces | NEXTGEN_CELO_2XL | 2X-Large | 3567s | 2.24 | 17.29 | SUCCESS |
| silver_celo_events | NEXTGEN_CELO_XL | X-Large | 2633s | 1.00 | 8.64 | SUCCESS |
| gold_celo_events | NEXTGEN_CELO_XL | X-Large | 1648s | 0.78 | 4.51 | SUCCESS |
| bronze_celo_events | NEXTGEN_CELO_XL | X-Large | 485s | 0.59 | 0 | SUCCESS |
| gold_celo_transactions | NEXTGEN_CELO_XL | X-Large | 558s | 0.18 | 0.83 | SUCCESS |
| silver_celo_transactions | NEXTGEN_CELO_XL | X-Large | 678s | 0.39 | 1.40 | SUCCESS |

**Key findings:**
- **Traces**: 2XL burst had 15-17 TB spillage across ALL layers (7-12x data scanned). Not cluster_by-induced — genuinely undersized. Current 3XL burst is justified.
- **Events**: XL burst has spillage at Silver/Gold but not Bronze. All complete successfully. Acceptable.
- **Transactions**: Moderate spillage on XL but completes in <12 min. Acceptable.

## Test Warehouse Overrides (from Dagster build log)

### Observed Test Durations (sorted by elapsed time)

| Test | Duration | Model | Status |
|------|----------|-------|--------|
| gold_transactions_fk_to_silver | 3062s (51.0 min) | Gold transactions | PASS |
| bronze_transactions_fk_to_raw | 2924s (48.7 min) | Bronze transactions | PASS |
| unique_gold_celo_transactions_transaction_hash | 2167s (36.1 min) | Gold transactions | PASS |
| bronze_l1_transactions_fk_to_raw | 1950s (32.5 min) | Bronze L1 transactions | PASS |
| gold_traces_rowcount_matches_silver | 1225s (20.4 min) | Gold traces | PASS |
| gold_events_rowcount_matches_silver | 467s (7.8 min) | Gold events | PASS |
| gold_transactions_rowcount_matches_silver | 406s (6.8 min) | Gold transactions | PASS |
| bronze_traces_rowcount_matches_raw | 185s (3.1 min) | Bronze traces | PASS |
| bronze_events_rowcount_matches_raw | 144s (2.4 min) | Bronze events | PASS |

### Applied Test Overrides

| Test | Layer | Table Rows | Previous WH | Override WH |
|------|-------|-----------|------------|-------------|
| bronze_transactions_fk_to_raw | Bronze | 1.2B | SMALL | **XL** |
| bronze_l1_transactions_fk_to_raw | Bronze | ~100M+ | SMALL | **XL** |
| gold_transactions_rowcount_matches_silver | Gold | 1.2B | SMALL | **XL** |
| unique (transaction_hash) | Gold | 1.2B | SMALL | **XL** |
| gold_transactions_fk_to_silver | Gold | 1.2B | SMALL | **XL** |
| gold_events_rowcount_matches_silver | Gold | 5.7B | SMALL | **XL** |
| gold_traces_rowcount_matches_silver | Gold | 20.8B | LARGE | **3XL** |
| gold_traces_fk_to_silver | Gold | 20.8B | LARGE | **3XL** |

## Deployment Readiness

| Check | Status |
|-------|--------|
| `+enabled` in dbt_project.yml | true (implicit) |
| `+group` in dbt_project.yml | `celo` |
| Dagster job | Cannot verify (external repo not present locally) |

## Warehouse Existence

| Warehouse | Exists? |
|-----------|---------|
| NEXTGEN_CELO_SMALL | Yes |
| NEXTGEN_CELO_MEDIUM | Yes |
| NEXTGEN_CELO_LARGE | Yes |
| NEXTGEN_CELO_XL | Yes |
| NEXTGEN_CELO_2XL | Yes |
| NEXTGEN_CELO_3XL | Yes |

No blockers — all referenced warehouses exist.

## Precedent

| Chain | Fact Type | Source Rows | Warehouse (incr/burst) | Status |
|-------|-----------|-------------|----------------------|--------|
| BSC | traces | 113.6B | MEDIUM/3XL | Active |
| Polygon | traces | 78.9B | LARGE/3XL | Active |
| Ethereum | traces | 16.1B | SMALL/XL | Active |

## Directory Staleness

| Fact Type | Documented WH | Actual Code WH |
|-----------|--------------|---------------|
| traces | MEDIUM/2XL | **LARGE/3XL** |

The directory doc for Celo traces is stale — warehouse was already upsized to LARGE/3XL.
