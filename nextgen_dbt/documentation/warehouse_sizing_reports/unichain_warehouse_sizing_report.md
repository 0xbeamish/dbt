# Warehouse Sizing Analysis: Unichain

**Provider:** Goldsky
**Fact Types:** blocks, events, transactions, traces
**Date:** 2026-03-08

## Source Row Counts

| Fact Type | Source Table | Row Count |
|-----------|-------------|-----------|
| traces | `LANDING_DATABASE.PROD_LANDING.RAW_UNICHAIN_TRACES_PARQUET` | 8.6B |
| events | `LANDING_DATABASE.PROD_LANDING.RAW_UNICHAIN_LOGS_PARQUET` | 413.5M |
| transactions | `LANDING_DATABASE.PROD_LANDING.RAW_UNICHAIN_TRANSACTIONS_PARQUET` | 402.0M |
| blocks | `LANDING_DATABASE.PROD_LANDING.RAW_UNICHAIN_BLOCKS_PARQUET` | 42.3M |

## Current Model Warehouse Sizing (unchanged)

All fact types, all layers: MEDIUM / 2XL with `cluster_by=["block_date"]` at Gold.

| Fact Type | Source Rows | Current (incr/burst) |
|-----------|-------------|---------------------|
| traces | 8.6B | MEDIUM/2XL |
| events | 413.5M | MEDIUM/2XL |
| transactions | 402.0M | MEDIUM/2XL |
| blocks | 42.3M | MEDIUM/2XL |

## Spillage Analysis (Full-Refresh on XL, last 14 days)

| Model | WH | Elapsed | TB Scanned | TB Spilled (Local) | Status |
|-------|-----|---------|-----------|-------------------|--------|
| raw_traces | XL | 3104s (52m) | 0.80 | 5.75 | SUCCESS |
| bronze_traces | XL | 3027s (50m) | 0.96 | 7.63 | SUCCESS |
| silver_traces | XL | 3495s (58m) | 0.65 | 7.43 | SUCCESS |
| gold_traces | XL | 2602s (43m) | 0.50 | 6.66 | SUCCESS |
| gold_transactions | XL | 365s | 0.08 | 0.27 | SUCCESS |
| bronze_transactions | XL | 275s | 0.07 | 0.00 | SUCCESS |
| gold_events | XL | 196s | 0.04 | 0.12 | SUCCESS |
| gold_blocks | XL | 105s | 0.01 | 0.01 | SUCCESS |

Traces spill 6-8 TB locally on XL but all complete successfully. Non-traces complete in <7 min.

## Test Warehouse Overrides (applied)

Traces table (8.6B materialized rows) causes tests running on MEDIUM to take 35-100 minutes, creating warehouse contention that blocks even small-table tests.

**Overrides applied:**

| Test | Layer | Schema File | Override |
|------|-------|-------------|---------|
| `bronze_traces_rowcount_matches_raw` (equal_rowcount) | Bronze | bronze/schema.yml | NEXTGEN_UNICHAIN_XL |
| `silver_traces_tx_exists_in_bronze_transactions` (relationships) | Silver | silver/schema.yml | NEXTGEN_UNICHAIN_XL |
| `gold_traces_rowcount_matches_silver` (equal_rowcount) | Gold | gold/schema.yml | NEXTGEN_UNICHAIN_XL |
| `gold_traces_fk_to_silver` (relationships) | Gold | gold/schema.yml | NEXTGEN_UNICHAIN_XL |

**Test durations from Dagster log (before overrides):**

| Test | Duration | Status |
|------|----------|--------|
| gold_blocks_rowcount_matches_bronze | 6300.60s (1.75h) | PASS |
| silver_events_tx_exists_in_bronze_transactions | 5967.36s (1.66h) | WARN 8 |
| gold_transactions_fk_to_bronze | 5923.84s (1.64h) | PASS |
| silver_traces_tx_exists_in_bronze_transactions | 5817.15s (1.61h) | WARN 6M |
| gold_events_rowcount_matches_silver | 5263.00s (1.46h) | PASS |
| gold_transactions_rowcount_matches_bronze | 5031.31s (1.40h) | PASS |
| bronze_transactions_fk_to_raw | 4498.58s (1.25h) | PASS |
| gold_blocks_fk_to_bronze | 4455.57s (1.24h) | PASS |
| bronze_blocks_rowcount_matches_raw | 3497.94s (58.3m) | PASS |
| bronze_transactions_rowcount_matches_raw | 3477.14s (58.0m) | PASS |
| bronze_events_rowcount_matches_raw | 3418.03s (57.0m) | PASS |
| bronze_traces_rowcount_matches_raw | 3408.90s (56.8m) | PASS |
| raw_transactions_tx_hash_not_null | 2147.44s (35.8m) | PASS |
| gold_traces_rowcount_matches_silver | 2123.41s (35.4m) | PASS |
| raw_events_block_timestamp_not_null | 2109.57s (35.2m) | PASS |

15 tests exceeded 10 minutes. Blocks tests taking 1-2h for 42M rows indicates severe warehouse contention from concurrent traces queries on MEDIUM.

## Warehouse Existence

| Warehouse | Exists? |
|-----------|---------|
| NEXTGEN_UNICHAIN_SMALL | Yes |
| NEXTGEN_UNICHAIN_MEDIUM | Yes |
| NEXTGEN_UNICHAIN_XL | Yes |
| NEXTGEN_UNICHAIN_2XL | Yes |

## Deployment Readiness

| Check | Status |
|-------|--------|
| `+enabled` in dbt_project.yml | true (default) |
| `+group` in dbt_project.yml | `unichain` |
| Dagster job | Running (confirmed by prod build log) |

## Test Coverage (vs ink reference)

Full parity with ink reference chain. No gaps.

## Config Alignment

All 14 model files perfectly aligned: `snowflake_warehouse` matches prehook first arg across all layers.
