# Transactions Enriched Validation: Worldchain

**Date:** 2026-04-14
**Status:** PASS

## Coverage
- Date range: 2026-03-15 to 2026-04-14 (31 days, 30-day window)
- 7-day rows: 9,300,000
- Daily row diff: 0 on all days (view uses LEFT JOINs only)
- Date gaps: None

## Gas Pricing
- Priced: **1.86%** (9,090,511 tx_fee=0 — 98.1% of 7-day rows)
- AVG gas_usd: $0.000156
- MEDIAN gas_usd: $0
- MAX gas_usd: $11.93
- Negative gas_usd: 0
- Unpriceable dates: None (for the priced subset)

## Legacy Anchor
- Legacy table: **No legacy table** — Worldchain is a nextgen-only chain.
- No comparison possible.

## Labels (VW_TRANSACTIONS_LABELED)
- App coverage: 0.00%
- Category coverage: 1.7%
- EOA rate: 1.7% (all category coverage comes from EOA fallback)

## Data Integrity
- NULL critical columns: All clean (0 NULLs across tx_hash, block_date, from_address, tx_fee, chain, artemis_chain_id, source_row_hash)
- Address validation: Clean (0 bad from_address, 0 bad to_address)
- Contract deployments (NULL to_address): 93 (expected)

## Pipeline Health
- View compile: PASS
- Query performance: All queries completed within expected range with partition pruning
- Data freshness: 2026-04-14 (0 days behind) — OK

## Notes
- **Nearly all transactions are zero-gas** (98.1%) — this is World Chain's gas sponsorship model where the protocol subsidizes gas for users. The 1.86% priced rate is correct and expected, not a pricing bug.
- Zero app labels in the dim for Worldchain. The 1.7% category coverage comes entirely from EOA fallback detection.
- Median gas_usd of $0 confirms the zero-gas sponsorship model — the typical Worldchain transaction pays nothing.
