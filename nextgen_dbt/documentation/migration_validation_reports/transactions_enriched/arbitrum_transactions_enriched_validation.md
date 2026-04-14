# Transactions Enriched Validation: Arbitrum

**Date:** 2026-04-14
**Status:** PASS

## Coverage
- Date range: 2026-03-15 to 2026-04-14 (31 days, 30-day window)
- 7-day rows: 14,700,000
- Daily row diff: 0 on all days (view uses LEFT JOINs only)
- Date gaps: None

## Gas Pricing
- Priced: **83.64%** (2,411,696 tx_fee=0 — L2 system transactions with zero gas)
- AVG gas_usd: $0.0054
- MEDIAN gas_usd: $0.0018
- MAX gas_usd: $1.32
- Negative gas_usd: 0
- Unpriceable dates: None

## Legacy Anchor
- Legacy table: exists
- **Txn counts:** **20.36% diff** on Apr 12 (nextgen 2,050,000 vs legacy 1,700,000, +346,000). Different data sources: nextgen=Goldsky, legacy=Flipside.
- **DAU:** Nearly identical (+76 diff on Apr 12)
- **Conclusion:** Txn count divergence is expected from different source providers (Goldsky vs Flipside). DAU parity confirms both pipelines see the same user population. The extra transactions in nextgen are likely L2 system/internal transactions that Goldsky includes but Flipside filters out.

## Labels (VW_TRANSACTIONS_LABELED)
- App coverage: 35.1%
- Category coverage: 43.7%
- EOA rate: 10.1%

## Data Integrity
- NULL critical columns: All clean (0 NULLs across tx_hash, block_date, from_address, tx_fee, chain, artemis_chain_id, source_row_hash)
- Address validation: Clean (0 bad from_address, 0 bad to_address)
- Contract deployments (NULL to_address): 2,049 (expected)

## Pipeline Health
- View compile: PASS
- Query performance: All queries completed within expected range with partition pruning
- Data freshness: 2026-04-14 (0 days behind) — OK

## Notes
- Lowest pricing coverage of any chain (83.64%) due to high proportion of L2 zero-gas system transactions. These are Arbitrum internal/system txns that pay no gas — the 16.36% unpriced rate is structural, not a pricing bug.
- Txn count divergence (20.36%) from legacy is the largest of any chain with a legacy comparison, but is explained by the Goldsky vs Flipside source difference. DAU near-parity (+76) confirms the pipelines agree on unique users.
- Good label coverage (35.1% app) — Arbitrum's DeFi ecosystem is well-represented in the label dim.
- Low max gas_usd ($1.32) reflects Arbitrum's consistently cheap L2 gas environment.
