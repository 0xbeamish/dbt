# Transactions Enriched Validation: Celo

**Date:** 2026-04-14
**Status:** PASS

## Coverage
- Date range: 2026-03-15 to 2026-04-14 (31 days, 30-day window)
- 7-day rows: 10,500,000
- Daily row diff: 0 on all days (view uses LEFT JOINs only)
- Date gaps: None

## Gas Pricing
- Priced: 95.60% (462,152 tx_fee=0)
- AVG gas_usd: $0.000253
- MEDIAN gas_usd: $0.00008
- MAX gas_usd: $23.40
- Negative gas_usd: 0
- Native token: CELO pricing — correct
- Unpriceable dates: None

## Legacy Anchor
- Legacy table: exists
- **Txn counts:** Exact match (0 diff on Apr 12)
- **DAU:** Exact match (0 diff on Apr 12)
- **Conclusion:** Perfect parity with legacy.

## Labels (VW_TRANSACTIONS_LABELED)
- App coverage: 0.14%
- Category coverage: 1.5%
- EOA rate: 1.3%

## Data Integrity
- NULL critical columns: All clean (0 NULLs across tx_hash, block_date, from_address, tx_fee, chain, artemis_chain_id, source_row_hash)
- Address validation: Clean (0 bad from_address, 0 bad to_address)
- Contract deployments (NULL to_address): 78 (expected)

## Pipeline Health
- View compile: PASS
- Query performance: All queries completed within expected range with partition pruning
- Data freshness: 2026-04-14 (0 days behind) — OK

## Notes
- Very low label coverage (0.14% app). Celo's ecosystem has minimal representation in the label dim.
- Extremely cheap gas ($0.000253 avg) — Celo is one of the cheapest chains in the portfolio.
- The 4.40% unpriced rate (462,152 tx_fee=0) is from zero-gas system transactions, consistent with L2 patterns seen on other chains after Celo's OP Stack migration.
- Low contract deployment count (78) reflects Celo's smaller developer ecosystem.
