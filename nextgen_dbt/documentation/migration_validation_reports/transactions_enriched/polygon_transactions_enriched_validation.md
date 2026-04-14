# Transactions Enriched Validation: Polygon

**Date:** 2026-04-14
**Status:** PASS

## Coverage
- Date range: 2026-03-15 to 2026-04-14 (31 days, 30-day window)
- Total rows (30-day): ~254,000,000
- 7-day rows: 69,900,000
- Daily row diff: 0 on all days (view uses LEFT JOINs only)
- Date gaps: None (31 dates)

## Gas Pricing
- Priced: 100.00% (1,068 tx_fee=0 — negligible)
- AVG gas_usd: $0.0069
- MEDIAN gas_usd: $0.0043
- MAX gas_usd: $69.53
- Negative gas_usd: 0
- Native token: MATIC via gas_token_coingecko_id='polygon-ecosystem-token' — correct
- Unpriceable dates: None

## Legacy Anchor
- Legacy table: exists
- **Txn counts:** Exact match (0 diff on Apr 12)
- **DAU:** Exact match (0 diff on Apr 12)
- **Conclusion:** Perfect parity with legacy.

## Labels (VW_TRANSACTIONS_LABELED)
- App coverage: 57.0%
- Category coverage: 58.9%
- EOA rate: 2.6%

## Data Integrity
- NULL critical columns: All clean (0 NULLs across tx_hash, block_date, from_address, tx_fee, chain, artemis_chain_id, source_row_hash)
- Address validation: Clean (0 bad from_address, 0 bad to_address)
- Contract deployments (NULL to_address): 4,698 (expected)

## Pipeline Health
- View compile: PASS
- Query performance: All queries completed within expected range with partition pruning
- Data freshness: 2026-04-14 (0 days behind) — OK

## Notes
- Highest label coverage of any chain (57.0% app). Polygon's ecosystem is well-represented in the label dim.
- Very low EOA rate (2.6%) — Polygon is heavily contract-interaction driven, with most transactions going through labeled protocols.
- Gas pricing is 100% with negligible zero-fee transactions. Avg gas cost ($0.0069) reflects Polygon's low-fee environment.
