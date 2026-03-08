# Warehouse Sizing Analysis: Worldchain

**Provider:** Goldsky
**Fact Types:** blocks, events, transactions, traces
**Date:** 2026-03-08

## Source Row Counts

| Fact Type | Source Table | Source Rows |
|-----------|-------------|-------------|
| traces | `LANDING_DATABASE.PROD_LANDING.RAW_WORLDCHAIN_TRACES_PARQUET` | 31.2B |
| events | `LANDING_DATABASE.PROD_LANDING.RAW_WORLDCHAIN_LOGS_PARQUET` | 7.0B |
| transactions | `LANDING_DATABASE.PROD_LANDING.RAW_WORLDCHAIN_TRANSACTIONS_PARQUET` | 653.6M |
| blocks | `LANDING_DATABASE.PROD_LANDING.RAW_WORLDCHAIN_BLOCKS_PARQUET` | 25.4M |

## Current Sizing (no model changes needed)

| Fact Type | Source Rows | Current (incr/burst) | Recommendation |
|-----------|-------------|---------------------|----------------|
| traces | 31.2B | LARGE/3XL | Keep — confirmed by spillage data |
| events | 7.0B | MEDIUM/XL | Keep — chain runs slowly |
| transactions | 653.6M | SMALL/XL | Keep |
| blocks | 25.4M | SMALL/XL | Keep |

## Spillage Analysis (Full-Refresh Performance)

| Model | Warehouse | Size | Elapsed | TB Scanned | TB Spilled (L+R) | Status |
|-------|-----------|------|---------|-----------|------------------|--------|
| gold_traces | 3XL | 3X-Large | 987s | 3.81 | 0 | SUCCESS |
| silver_traces | 3XL | 3X-Large | 7302s | 2.97 | 47.16 | SUCCESS |
| bronze_traces | 3XL | 3X-Large | 5720s | 7.56 | 55.93 | SUCCESS |
| bronze_traces | **2XL** | 2X-Large | 10908s | 7.56 | **95.36** | **FAIL** |
| silver_events | XL | X-Large | 4497s | 1.28 | 11.81 | SUCCESS |
| gold_events | XL | X-Large | 2905s | 1.09 | 7.25 | SUCCESS |
| gold_transactions | XL | X-Large | 1743s | 0.44 | 2.04 | SUCCESS |

- Traces 3XL is confirmed necessary — Bronze traces FAILED on 2XL (95 TB spillage)
- Gold traces: zero spillage on 3XL (cluster_by already removed)
- Events XL: Moderate spillage (7-12 TB) but all succeeded

## Test Warehouse Overrides Applied

Tests scan the FULL materialized table regardless of incremental vs full-refresh. Without overrides, expensive tests run on the small incremental warehouse, causing multi-hour bottlenecks.

| Test | Layer | Table Rows | Previous WH | Override WH | Observed Duration |
|------|-------|-----------|-------------|-------------|-------------------|
| bronze_transactions_fk_to_raw | Bronze | 653M | SMALL | **XL** | 5245s (1.5h) |
| bronze_transactions_rowcount_matches_raw | Bronze | 653M | SMALL | **XL** | 4765s (1.3h) |
| gold_transactions_fk_to_bronze | Gold | 653M | SMALL | **XL** | 6149s (1.7h) |
| gold_transactions_rowcount_matches_bronze | Gold | 653M | SMALL | **XL** | 5030s (1.4h) |
| bronze_events_rowcount_matches_raw | Bronze | 7.0B | MEDIUM | **2XL** | 3492s (58m) |
| silver_events_tx_exists_in_bronze_transactions | Silver | 7.0B | MEDIUM | **2XL** | 9410s (2.6h) |
| gold_events_rowcount_matches_silver | Gold | 7.0B | MEDIUM | **2XL** | 1033s (17m) |
| bronze_traces_rowcount_matches_raw | Bronze | 31.2B | LARGE | **3XL** | 5523s (1.5h) |
| silver_traces_tx_exists_in_bronze_transactions | Silver | 31.2B | LARGE | **3XL** | (not completed in log) |
| gold_traces_rowcount_matches_silver | Gold | 31.2B | LARGE | **3XL** | (not completed in log) |

## Deployment Readiness

| Check | Status |
|-------|--------|
| `+enabled` in dbt_project.yml | true (implicit default) |
| `+group` in dbt_project.yml | `worldchain` |
| Dagster job | Cannot verify (file not accessible locally) |

## Warehouse Existence

All needed warehouses verified: SMALL, MEDIUM, LARGE, XL, 2XL, 3XL.

## Test Coverage (vs Ink reference)

No gaps — worldchain has full test parity with ink across all layers.

## Config Alignment

All models have `snowflake_warehouse` matching the prehook first arg. No misalignment detected.
No `cluster_by` on non-Gold layers. Gold traces correctly has no `cluster_by`.
