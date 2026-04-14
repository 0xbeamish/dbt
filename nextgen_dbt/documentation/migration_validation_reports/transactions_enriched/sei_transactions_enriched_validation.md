# Transactions Enriched Validation: Sei

**Date:** 2026-04-14
**Status:** PASS

## Coverage
- Date range: 2026-03-15 to 2026-04-14 (31 days, 30-day window)
- 7-day rows: 9,800,000
- Daily row diff: 0 on all days (view uses LEFT JOINs only)
- Date gaps: None

## Gas Pricing
- Priced: 99.98% (2,411 tx_fee=0 — negligible)
- AVG gas_usd: $0.000186
- MEDIAN gas_usd: $0.000063
- MAX gas_usd: $29.89
- Negative gas_usd: 0
- Native token: SEI pricing — correct
- Unpriceable dates: None

## Legacy Anchor
- Legacy table: exists
- **Txn counts:** Exact match (0 diff on Apr 12)
- **DAU:** Exact match (0 diff on Apr 12)
- **Conclusion:** Perfect parity with legacy.

## Labels (VW_TRANSACTIONS_LABELED)
- App coverage: **81.84%**
- Category coverage: 82.7%
- EOA rate: 2.95%

## Data Integrity
- NULL critical columns: All clean (0 NULLs across tx_hash, block_date, from_address, tx_fee, chain, artemis_chain_id, source_row_hash)
- Address validation: Clean (0 bad from_address, 0 bad to_address)
- Contract deployments (NULL to_address): 141 (expected)

## Pipeline Health
- View compile: PASS
- Query performance: All queries completed within expected range with partition pruning
- Data freshness: 2026-04-14 (0 days behind) — OK

## Notes
- Highest label coverage of all chains (81.84% app). Sei's ecosystem is exceptionally well-labeled in the dim — nearly all contract interactions map to known protocols.
- Near-perfect pricing (99.98%) with very low avg gas ($0.000186). Sei is one of the cheapest chains in the portfolio.
- Low EOA rate (2.95%) — Sei activity is overwhelmingly contract interactions, consistent with its DeFi-focused ecosystem.
- The tight gap between app coverage (81.84%) and category coverage (82.7%) means almost all categorized transactions come from labeled apps, not EOA fallback.
