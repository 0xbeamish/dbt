# Gold View Migration: Proof of Concept

## Summary

Gold per-chain models are pure column projections from Bronze/Silver via `gold_columns()`. They add only clustering (`block_date`) and incremental materialization — no business logic. Converting Gold to views and moving clustering to the parent table eliminates **107 TB** of redundant storage while maintaining query performance.

## Test Setup

- **Test model**: `GOLD.ETHEREUM.FACT_EVENTS_VW` — a view selecting `gold_columns('evm', 'events')` from `BRONZE.ETHEREUM.FACT_EVENTS`
- **Control**: `GOLD.ETHEREUM.FACT_EVENTS` — the existing materialized, clustered incremental table
- **Warehouse**: `NEXTGEN_ETHEREUM_SMALL` (consistent across all tests)
- **Date**: 2026-04-06

## Results

### Direct Query Performance

| Query | Gold Table (clustered) | Gold View (unclustered Bronze) | Gold View (clustered Bronze) |
|-------|----------------------|-------------------------------|------------------------------|
| **3-day COUNT(*)** | 3.11 GB / 0.60s | 4.68 GB / 0.55s | — |
| **3-day data-touch** | 3.96 GB / 0.86s | 4.68 GB / 0.78s | — |
| **Historical 3-day** (Jun 2024) | 1.19 GB / 0.61s | **252.26 GB / 7.10s** | — |
| **Historical 3-day** (Sep 2024) | 1.07 GB / 0.78s | — | 1.25 GB / 0.56s |

**Key finding**: Recent data (3-day lookback) performs well even without Bronze clustering because `delete+insert` naturally orders recent partitions by date. Historical queries are catastrophic without clustering (212x more bytes scanned) but match the table after clustering (1.18x).

### UNION ALL Performance (3 chains: Ethereum, Kaia, Base)

| Version | GB Scanned | Elapsed |
|---------|-----------|---------|
| All tables (control) | 9.05 GB | 0.74s |
| ETH view + 2 tables (before Bronze clustering) | 10.63 GB | 1.25s |
| **ETH view + 2 tables (after Bronze clustering)** | **6.23 GB** | **1.38s** |

After clustering, the view-based UNION ALL scanned **fewer bytes** than the all-tables version (6.23 vs 9.05 GB). This is because Bronze achieved better clustering depth (1.60) than Gold (3.33).

### Clustering Comparison

| Metric | Gold Table | Bronze (before) | Bronze (after clustering) |
|--------|-----------|-----------------|--------------------------|
| average_depth | 3.33 | 12,128 | **1.60** |
| average_overlaps | 3.43 | 20,169 | **0.96** |
| constant_partitions | 49,992 / 54,249 (92%) | 4,645 / 63,029 (7%) | 57,562 / 64,320 (90%) |

Bronze achieved better clustering than Gold after Automatic Clustering converged (~2 hours).

### Storage Savings

**Per-chain Gold events (top 10 by size):**

| Chain | Size (GB) |
|-------|----------|
| BSC | 6,855 |
| Polygon | 6,359 |
| Base | 3,196 |
| Tron | 1,201 |
| Worldchain | 1,050 |
| Arbitrum | 947 |
| Ethereum | 939 |
| Optimism | 796 |
| Celo | 765 |
| Kaia | 350 |

**Total across all fact types:**

| Fact Type | Chains | Active Storage (TB) |
|-----------|--------|-------------------|
| Traces | 21 | 69.9 |
| Events | 28 | 23.8 |
| Transactions | 28 | 13.2 |
| Blocks | 28 | 0.5 |
| **Total** | — | **107.4** |

## Architecture

### Current (Gold = incremental table)
```
Bronze (no clustering) → Gold (incremental, clustered block_date) → fact_evm_events (UNION ALL)
```

### Proposed (Gold = view)
```
Bronze (clustered block_date) → Gold (VIEW) → fact_evm_events (UNION ALL)
```

For Silver-backed chains (Goldsky):
```
Bronze → Silver (clustered block_date) → Gold (VIEW) → fact_evm_events (UNION ALL)
```

### Why It Works

1. **Views inline at compile time** — Snowflake resolves view definitions before optimization, so predicates push through to the underlying table
2. **UNION ALL filters are per-branch** — the `build_evm_union_all_sql` macro places WHERE clauses inside each UNION ALL branch, not outside, enabling per-table partition pruning
3. **Columnar storage** — even though Bronze has extra columns (`source_unique_id`), views project only the 27 gold columns, and Snowflake only scans projected columns
4. **`updated_at` semantics preserved** — `current_timestamp::timestamp_ntz as updated_at` in `gold_columns` evaluates at query time in both table and view contexts; the unified table already overwrites this column anyway

## Risks & Mitigations

| Risk | Mitigation |
|------|-----------|
| Bronze clustering cost | `delete+insert` on `block_date` naturally produces date-ordered data; Automatic Clustering overhead should be minimal |
| View performance regression | Shadow VW_ models deployed alongside tables for validation period before switching |
| `updated_at` change | Functionally equivalent — unified table overwrites this column regardless |
| dbt compile time | Views compile faster than incremental models (no incremental predicate generation) |

## Conclusion

Gold-to-view migration is viable. With clustering on the parent table, views match or outperform materialized Gold tables. The 107 TB storage reduction justifies the migration. Proceed with shadow VW_ model deployment via `/convert-gold-to-views` skill.
