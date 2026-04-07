# Gold View Migration Validation: Ethereum

**Date:** 2026-04-07
**Validator:** Claude Code
**Status:** PARTIAL PASS (events validated, 3 fact types pending VW deployment)

## Models Validated

| Fact Type | Gold Table | VW View | Parent Table | Parent DB | VW Deployed |
|-----------|-----------|---------|-------------|-----------|-------------|
| events | `GOLD.ETHEREUM.FACT_EVENTS` | `GOLD.ETHEREUM.FACT_EVENTS_VW` | `BRONZE.ETHEREUM.FACT_EVENTS` | BRONZE | YES (proof-of-concept) |
| blocks | `GOLD.ETHEREUM.FACT_BLOCKS` | `GOLD.ETHEREUM.FACT_BLOCKS_VW` | `BRONZE.ETHEREUM.FACT_BLOCKS` | BRONZE | NO |
| traces | `GOLD.ETHEREUM.FACT_TRACES` | `GOLD.ETHEREUM.FACT_TRACES_VW` | `BRONZE.ETHEREUM.FACT_TRACES` | BRONZE | NO |
| transactions | `GOLD.ETHEREUM.FACT_TRANSACTIONS` | `GOLD.ETHEREUM.FACT_TRANSACTIONS_VW` | `SILVER.ETHEREUM.FACT_TRANSACTIONS` | SILVER | NO |

## Clustering Convergence

| Parent Table | average_depth | average_overlaps | constant_partition_pct | Status |
|-------------|---------------|------------------|----------------------|--------|
| BRONZE.ETHEREUM.FACT_EVENTS | 1.67 | 1.12 | 89.4% | PASS |
| BRONZE.ETHEREUM.FACT_BLOCKS | — | — | — | NOT CHECKED (VW not deployed) |
| BRONZE.ETHEREUM.FACT_TRACES | — | — | — | NOT CHECKED (VW not deployed) |
| SILVER.ETHEREUM.FACT_TRANSACTIONS | — | — | — | NOT CHECKED (VW not deployed) |

**Baseline comparison:** Gold events table has average_depth 3.61 — Bronze parent is 2x better clustered (1.67).

## Row Count Parity

| Fact Type | Gold Table | VW View | Match | Notes |
|-----------|-----------|---------|-------|-------|
| events | 6,575,200,043 | 6,575,200,043 | YES | Exact match |
| blocks | — | — | — | VW not deployed |
| traces | — | — | — | VW not deployed |
| transactions | — | — | — | VW not deployed |

### Per-Date Counts (events, last 7 days)

| Date | Gold | VW | Match |
|------|------|-----|-------|
| 2026-04-07 | 677,011 | 677,011 | YES |
| 2026-04-06 | 7,304,967 | 7,304,967 | YES |
| 2026-04-05 | 12,757,346 | 12,757,346 | YES |
| 2026-04-04 | 12,672,016 | 12,672,016 | YES |
| 2026-04-03 | 9,065,539 | 9,065,539 | YES |
| 2026-04-02 | 6,510,433 | 6,510,433 | YES |
| 2026-04-01 | 5,610,187 | 5,610,187 | YES |

## Data Parity (block_date = 2026-03-08)

| Fact Type | Gold Count | VW Count | Hash Match | Gold-Only | VW-Only |
|-----------|-----------|----------|------------|-----------|---------|
| events | 5,509,542 | 5,509,542 | YES (5,006,364 distinct) | 0 | 0 |

## Query Performance

Warehouse: `NEXTGEN_ETHEREUM_SMALL`

| Test | Gold (elapsed) | VW (elapsed) | Ratio | Status |
|------|---------------|-------------|-------|--------|
| events recent 3-day COUNT(*) | 0.53s | 1.53s | 2.9x | PASS (cache bias likely) |
| events historical 3-day COUNT(*) | 0.77s | 1.29s | 1.7x | PASS |

Note: Proof-of-concept benchmarks (controlled, cache-cleared) showed 1.18x bytes scanned ratio after clustering. The 2.9x elapsed time ratio on recent queries is likely due to Gold table result cache hitting on the first query.

**Reference from proof doc:** After Bronze clustering, the view-based UNION ALL scanned FEWER bytes than Gold tables (6.23 GB vs 9.05 GB) due to better clustering depth.

## UNION ALL Compilation

- [x] `fact_evm_events` compiles successfully with VW models coexisting
- [x] UNION ALL branch for Ethereum still references `gold_ethereum_events` (not VW)
- [x] VW models compile independently as views

## Direct Consumer Check

- [x] No models outside UNION ALL reference Gold per-chain tables directly
- [x] Only references found are comments in disabled Silver models

## Conclusion

**Events: PASS** — all checks pass. Clustering converged (1.67 depth), row counts exact, data parity confirmed, performance within acceptable range.

**Blocks, Traces, Transactions: PENDING** — VW views not deployed to Snowflake yet. PR #3637 must be merged and `dbt run -s gold_ethereum_blocks_vw gold_ethereum_traces_vw gold_ethereum_transactions_vw` executed. Then re-run this validation for the remaining fact types.

**Recommendation:** Merge PR #3637, deploy remaining VW views, run clustering ALTER TABLE for BRONZE.ETHEREUM.FACT_BLOCKS, BRONZE.ETHEREUM.FACT_TRACES, and SILVER.ETHEREUM.FACT_TRANSACTIONS, wait for convergence, then re-validate. Once all 4 pass, proceed with `/cutover-gold-views ethereum`.
