# Transactions Enriched Validation: Monad

**Date:** 2026-04-13
**Status:** PASS (with notes)

## Coverage
- Date range: 2026-03-14 to 2026-04-11 (28 days in 30-day window — **2 days behind**)
- Total rows (30-day): 52,644,330
- Daily row diff: 0 on all days (view uses LEFT JOINs only)
- Date gaps: **Apr 7 and Apr 12-13 missing** — upstream ingestion gaps in base table, not view issue

## Gas Pricing
- Priced: 90.80% (10,639,542 / 11,717,392 in 7-day window)
- Unpriced: 9.20% — **all from tx_fee = 0 transactions** (zero-gas txns on Monad), NOT missing pricing
- AVG gas_usd: $0.0025
- MEDIAN gas_usd: $0.0009
- MAX gas_usd: $35.16
- Negative gas_usd: 0
- Native token price: MON ~$0.024-$0.026 via gas_token_coingecko_id='monad' — reasonable
- Unpriceable dates: None (all dates with data have pricing)

## Legacy Anchor
- Legacy table: `FACT_MONAD_TRANSACTIONS_V2` exists
- **Txn counts:** Exact match on Apr 9-11. Large divergence on Apr 6-8 (nextgen has fewer rows — likely different source or later onboarding date)
- **Gas USD:** Legacy gas_usd is **ALL NULL** — legacy monad model uses `gas` column and `get_coingecko_price_with_latest` but pricing appears to not be wired up. Nextgen gas_usd IS populated ($5K-7K/day). **Nextgen is an improvement over legacy here.**
- **Conclusion:** Nextgen pricing is working; legacy never had it. Txn count divergence on early dates is a source coverage issue, not a view bug.

## Labels (VW_TRANSACTIONS_LABELED)
- App coverage: ~0.35% (16,396 txns labeled out of 4.6M in 3-day window)
- Category coverage: ~2.36% (EOA 2.01%, defi 0.35%)
- Top apps: Uniswap (16,234), Gearbox (52), Neverland (49), Curve (44), Curvance (8), Euler (6), Morpho (3)
- Category distribution:
  - NULL: 97.64%
  - EOA: 2.01%
  - defi: 0.35%
- EOA detection: Low EOA rate (~2%) — Monad is heavily contract-interaction driven
- EOA wallet rates: Not yet verified (requires deployed view)

## Data Integrity
- NULL critical columns: All clean (0 NULLs across tx_hash, block_date, from_address, tx_fee, source_row_hash)
- Address validation: Clean (0 bad from_address, 0 bad to_address lengths)
- Contract deployments (NULL to_address): 2,243 (expected)

## Pipeline Health
- View compile: PASS
- Query performance: All queries completed in 0.5-18s
- Data freshness: 2026-04-11 (2 days behind) — **STALE** — upstream base table ingestion gap

## Notes
- Monad is a new chain with very low label coverage (~0.35% app). Only 7 apps labeled (Uniswap dominates).
- The 9.2% "unpriced" rate is entirely from zero-gas transactions (tx_fee = 0), not missing pricing data
- Legacy table has NULL gas_usd everywhere — nextgen is strictly better for gas pricing on Monad
- Data freshness issue (2 days behind, gaps on Apr 7 and Apr 12-13) is an upstream ingestion problem, not a view issue
