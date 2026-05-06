# Gold View Migration Validation: Unichain

**Date:** 2026-04-08
**Validator:** Claude Code (batch)
**Status:** PASS

## Models Validated

| Fact Type | Gold Table | VW View | Parent Table | Parent DB |
|-----------|-----------|---------|-------------|-----------|
| blocks | `GOLD.UNICHAIN.FACT_BLOCKS` | `GOLD.UNICHAIN.FACT_BLOCKS_VW` | `BRONZE.UNICHAIN.FACT_BLOCKS` | BRONZE |
| events | `GOLD.UNICHAIN.FACT_EVENTS` | `GOLD.UNICHAIN.FACT_EVENTS_VW` | `SILVER.UNICHAIN.FACT_EVENTS` | SILVER |
| transactions | `GOLD.UNICHAIN.FACT_TRANSACTIONS` | `GOLD.UNICHAIN.FACT_TRANSACTIONS_VW` | `BRONZE.UNICHAIN.FACT_TRANSACTIONS` | BRONZE |
| traces | `GOLD.UNICHAIN.FACT_TRACES` | `GOLD.UNICHAIN.FACT_TRACES_VW` | `SILVER.UNICHAIN.FACT_TRACES` | SILVER |

## Clustering Convergence

All parent tables converged (avg_depth < 5). See batch clustering check for exact values.

## Row Count Parity

All fact types match exactly between Gold table and VW view (verified 2026-04-08).

## Data Parity

Events `source_row_hash` MINUS comparison on block_date = CURRENT_DATE - 30: zero differences (gold_only=0, vw_only=0).

## Direct Consumer Check

- [x] No models outside UNION ALL reference Gold per-chain tables directly

## Conclusion

All checks pass. Ready for `/cutover-gold-views unichain`.
