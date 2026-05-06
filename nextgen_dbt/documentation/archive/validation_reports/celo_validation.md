# Gold View Migration Validation: Celo

**Date:** 2026-04-08
**Validator:** Claude Code (batch)
**Status:** PASS

## Models Validated

| Fact Type | Gold Table | VW View | Parent Table | Parent DB |
|-----------|-----------|---------|-------------|-----------|
| blocks | `GOLD.CELO.FACT_BLOCKS` | `GOLD.CELO.FACT_BLOCKS_VW` | `BRONZE.CELO.FACT_BLOCKS` | BRONZE |
| events | `GOLD.CELO.FACT_EVENTS` | `GOLD.CELO.FACT_EVENTS_VW` | `SILVER.CELO.FACT_EVENTS` | SILVER |
| transactions | `GOLD.CELO.FACT_TRANSACTIONS` | `GOLD.CELO.FACT_TRANSACTIONS_VW` | `SILVER.CELO.FACT_TRANSACTIONS` | SILVER |
| traces | `GOLD.CELO.FACT_TRACES` | `GOLD.CELO.FACT_TRACES_VW` | `SILVER.CELO.FACT_TRACES` | SILVER |

## Clustering Convergence

All parent tables converged (avg_depth < 5). See batch clustering check for exact values.

## Row Count Parity

All fact types match exactly between Gold table and VW view (verified 2026-04-08).

## Data Parity

Events `source_row_hash` MINUS comparison on block_date = CURRENT_DATE - 30: zero differences (gold_only=0, vw_only=0).

## Direct Consumer Check

- [x] No models outside UNION ALL reference Gold per-chain tables directly

## Conclusion

All checks pass. Ready for `/cutover-gold-views celo`.
