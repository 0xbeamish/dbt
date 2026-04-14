# Transactions Enriched Validation: Optimism

**Date:** 2026-04-14
**Status:** PASS

## Coverage
- Date range: 2026-03-15 to 2026-04-14 (31 days, 30-day window)
- 7-day rows: 14,200,000
- Daily row diff: 0 on all days (view uses LEFT JOINs only)
- Date gaps: None

## Gas Pricing
- Priced: 97.83% (307,713 tx_fee=0)
- AVG gas_usd: $0.00094
- MEDIAN gas_usd: $0.000027
- MAX gas_usd: $185.49
- Negative gas_usd: 0
- Native token: ETH pricing via L2 gas token — correct
- Unpriceable dates: None

## Legacy Anchor
- Legacy table: exists
- **Txn counts:** Near-exact (77 txn diff on Apr 12 — essentially zero)
- **DAU:** Near-exact (20 DAU diff on Apr 12 — essentially zero)
- **Conclusion:** Effectively perfect parity with legacy. The 77-txn and 20-DAU differences are negligible on a base of 14M+ transactions.

## Labels (VW_TRANSACTIONS_LABELED)
- App coverage: 2.4%
- Category coverage: 2.8%
- EOA rate: 0.6%

## Data Integrity
- NULL critical columns: All clean (0 NULLs across tx_hash, block_date, from_address, tx_fee, chain, artemis_chain_id, source_row_hash)
- Address validation: Clean (0 bad from_address, 0 bad to_address)
- Contract deployments (NULL to_address): 1,328 (expected)

## Pipeline Health
- View compile: PASS
- Query performance: All queries completed within expected range with partition pruning
- Data freshness: 2026-04-14 (0 days behind) — OK

## Notes
- Very low label coverage (2.4% app) and very low EOA rate (0.6%). Optimism is almost entirely contract interactions with unlabeled contracts — the vast majority of transactions go to contracts not yet in the label dim.
- Gas pricing via ETH indirection works correctly. Avg gas ($0.00094) and median ($0.000027) reflect Optimism's extremely cheap L2 environment.
- The 2.17% unpriced rate (307,713 tx_fee=0) is from L2 system transactions, consistent with the pattern seen on other OP Stack chains.
