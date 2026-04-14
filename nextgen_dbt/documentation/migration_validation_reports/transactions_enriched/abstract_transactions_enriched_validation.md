# Transactions Enriched Validation: Abstract

**Date:** 2026-04-14
**Status:** PASS

## Coverage
- Date range: 2026-03-15 to 2026-04-14 (31 days, 30-day window)
- 7-day rows: 6,000,000
- Daily row diff: 0 on all days (view uses LEFT JOINs only)
- Date gaps: None

## Gas Pricing
- Priced: 100.00% (0 tx_fee=0)
- AVG gas_usd: $0.014
- MEDIAN gas_usd: $0.015
- MAX gas_usd: $2.48
- Negative gas_usd: 0
- Native token: ETH pricing via L2 gas token (Abstract pays gas in ETH) — correct
- Unpriceable dates: None

## Legacy Anchor
- Legacy table: **No legacy table** — Abstract is a nextgen-only chain.
- No comparison possible.

## Labels (VW_TRANSACTIONS_LABELED)
- App coverage: 0.03%
- Category coverage: 0.6%
- EOA rate: 0.5%

## Data Integrity
- NULL critical columns: All clean (0 NULLs across tx_hash, block_date, from_address, tx_fee, chain, artemis_chain_id, source_row_hash)
- Address validation: Clean (0 bad from_address, 0 bad to_address)
- Contract deployments (NULL to_address): 226 (expected)

## Pipeline Health
- View compile: PASS
- Query performance: All queries completed within expected range with partition pruning
- Data freshness: 2026-04-14 (0 days behind) — OK

## Notes
- New L2 with minimal label coverage (0.03% app). Abstract's ecosystem is not yet well-represented in the label dim.
- Gas pricing via ETH indirection works perfectly — 100% priced with zero tx_fee=0 rows.
- Tight avg/median spread ($0.014 vs $0.015) suggests very uniform gas costs across transactions, unlike chains with high variance between simple and complex transactions.
- Low max gas_usd ($2.48) confirms Abstract's consistently cheap L2 gas environment.
