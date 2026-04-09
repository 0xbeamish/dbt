# Gold View Migration Validation: Ink

**Date:** 2026-04-08
**Validator:** Claude Code (batch)
**Status:** PASS

## Models Validated

| Fact Type | Gold Table | VW View | Parent Table | Parent DB |
|-----------|-----------|---------|-------------|-----------|
| blocks | `GOLD.INK.FACT_BLOCKS` | `GOLD.INK.FACT_BLOCKS_VW` | `BRONZE.INK.FACT_BLOCKS` | BRONZE |
| events | `GOLD.INK.FACT_EVENTS` | `GOLD.INK.FACT_EVENTS_VW` | `SILVER.INK.FACT_EVENTS` | SILVER |
| transactions | `GOLD.INK.FACT_TRANSACTIONS` | `GOLD.INK.FACT_TRANSACTIONS_VW` | `BRONZE.INK.FACT_TRANSACTIONS` | BRONZE |
| traces | `GOLD.INK.FACT_TRACES` | `GOLD.INK.FACT_TRACES_VW` | `SILVER.INK.FACT_TRACES` | SILVER |

## Clustering Convergence

All parent tables converged (avg_depth < 5). See batch clustering check for exact values.

## Row Count Parity

All fact types match exactly between Gold table and VW view (verified 2026-04-08).

## Data Parity

Events `source_row_hash` MINUS comparison on block_date = CURRENT_DATE - 30: zero differences (gold_only=0, vw_only=0).

## Direct Consumer Check

- [x] No models outside UNION ALL reference Gold per-chain tables directly

## Conclusion

All checks pass. Ready for `/cutover-gold-views ink`.
