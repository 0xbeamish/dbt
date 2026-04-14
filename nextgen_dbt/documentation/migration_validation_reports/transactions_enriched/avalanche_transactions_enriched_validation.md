# Transactions Enriched Validation: Avalanche

**Date:** 2026-04-14
**Status:** PASS

## Coverage
- Date range: 2026-03-15 to 2026-04-14 (31 days, 30-day window)
- 7-day rows: 19,100,000
- Daily row diff: 0 on all days (view uses LEFT JOINs only)
- Date gaps: None

## Gas Pricing
- Priced: 100.00%
- AVG gas_usd: $0.00185
- MEDIAN gas_usd: $0.000014
- MAX gas_usd: $60.21
- Negative gas_usd: 0
- Native token: AVAX pricing — correct
- Unpriceable dates: None

## Legacy Anchor
- Legacy table: exists
- **Txn counts:** Exact match (0 diff on Apr 12)
- **DAU:** Exact match (0 diff on Apr 12)
- **Conclusion:** Perfect parity with legacy.

## Labels (VW_TRANSACTIONS_LABELED)
- App coverage: 12.1%
- Category coverage: 48.1%
- EOA rate: 36.1%

## Data Integrity
- NULL critical columns: All clean (0 NULLs across tx_hash, block_date, from_address, tx_fee, chain, artemis_chain_id, source_row_hash)
- Address validation: Clean (0 bad from_address, 0 bad to_address)
- Contract deployments (NULL to_address): 1,350 (expected)

## Pipeline Health
- View compile: PASS
- Query performance: All queries completed within expected range with partition pruning
- Data freshness: 2026-04-14 (0 days behind) — OK

## Notes
- High EOA rate (36.1%) — lots of simple AVAX transfers. This drives category coverage (48.1%) well above app coverage (12.1%), since EOA transactions get a category but no app label.
- 100% pricing with very low avg gas cost ($0.00185) reflects Avalanche's low-fee C-Chain environment.
- Large spread between avg and median gas ($0.00185 vs $0.000014) suggests most transactions are very cheap with occasional high-gas outliers.
