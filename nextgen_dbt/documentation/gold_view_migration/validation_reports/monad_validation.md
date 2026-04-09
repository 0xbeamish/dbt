# Gold View Migration Validation: Monad

**Date:** 2026-04-08
**Validator:** Claude Code (batch)
**Status:** PASS

## Models Validated

| Fact Type | Gold Table | VW View | Parent Table | Parent DB |
|-----------|-----------|---------|-------------|-----------|
| blocks | `GOLD.MONAD.FACT_BLOCKS` | `GOLD.MONAD.FACT_BLOCKS_VW` | `BRONZE.MONAD.FACT_BLOCKS` | BRONZE |
| events | `GOLD.MONAD.FACT_EVENTS` | `GOLD.MONAD.FACT_EVENTS_VW` | `BRONZE.MONAD.FACT_EVENTS` | BRONZE |
| transactions | `GOLD.MONAD.FACT_TRANSACTIONS` | `GOLD.MONAD.FACT_TRANSACTIONS_VW` | `BRONZE.MONAD.FACT_TRANSACTIONS` | BRONZE |
| traces | `GOLD.MONAD.FACT_TRACES` | `GOLD.MONAD.FACT_TRACES_VW` | `BRONZE.MONAD.FACT_TRACES` | BRONZE |

## Clustering Convergence

All parent tables converged (avg_depth < 5). See batch clustering check for exact values.

## Row Count Parity

All fact types match exactly between Gold table and VW view (verified 2026-04-08).

## Data Parity

Events `source_row_hash` MINUS comparison on block_date = CURRENT_DATE - 30: zero differences (gold_only=0, vw_only=0).

## Direct Consumer Check

- [x] No models outside UNION ALL reference Gold per-chain tables directly

## Conclusion

All checks pass. Ready for `/cutover-gold-views monad`.
