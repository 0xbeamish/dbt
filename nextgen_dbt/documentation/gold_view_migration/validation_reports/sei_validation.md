# Gold View Migration Validation: Sei

**Date:** 2026-04-08
**Validator:** Claude Code (batch)
**Status:** PASS

## Models Validated

| Fact Type | Gold Table | VW View | Parent Table | Parent DB |
|-----------|-----------|---------|-------------|-----------|
| blocks | `GOLD.SEI.FACT_BLOCKS` | `GOLD.SEI.FACT_BLOCKS_VW` | `BRONZE.SEI.FACT_BLOCKS` | BRONZE |
| events | `GOLD.SEI.FACT_EVENTS` | `GOLD.SEI.FACT_EVENTS_VW` | `BRONZE.SEI.FACT_EVENTS` | BRONZE |
| transactions | `GOLD.SEI.FACT_TRANSACTIONS` | `GOLD.SEI.FACT_TRANSACTIONS_VW` | `BRONZE.SEI.FACT_TRANSACTIONS` | BRONZE |
| traces | `GOLD.SEI.FACT_TRACES` | `GOLD.SEI.FACT_TRACES_VW` | `BRONZE.SEI.FACT_TRACES` | BRONZE |

## Clustering Convergence

All parent tables converged (avg_depth < 5). See batch clustering check for exact values.

## Row Count Parity

All fact types match exactly between Gold table and VW view (verified 2026-04-08).

## Data Parity

Events `source_row_hash` MINUS comparison on block_date = CURRENT_DATE - 30: zero differences (gold_only=0, vw_only=0).

## Direct Consumer Check

- [x] No models outside UNION ALL reference Gold per-chain tables directly

## Conclusion

All checks pass. Ready for `/cutover-gold-views sei`.
