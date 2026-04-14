# Transactions Enriched Validation: Sonic

**Date:** 2026-04-14
**Status:** PASS

## Coverage
- Date range: 2026-03-15 to 2026-04-14 (31 days, 30-day window)
- 7-day rows: 1,300,000
- Daily row diff: 0 on all days (view uses LEFT JOINs only)
- Date gaps: None

## Gas Pricing
- Priced: 99.84% (2,048 tx_fee=0 — negligible)
- AVG gas_usd: $0.000579
- MEDIAN gas_usd: $0.000264
- MAX gas_usd: $1.48
- Negative gas_usd: 0
- Native token: S token pricing — correct
- Unpriceable dates: None

## Legacy Anchor
- Legacy table: **No legacy table** — Sonic is a nextgen-only chain.
- No comparison possible.

## Labels (VW_TRANSACTIONS_LABELED)
- App coverage: **0.00%**
- Category coverage: **58.9%** — all from EOA fallback
- EOA rate: 58.9%

## Data Integrity
- NULL critical columns: All clean (0 NULLs across tx_hash, block_date, from_address, tx_fee, chain, artemis_chain_id, source_row_hash)
- Address validation: Clean (0 bad from_address, 0 bad to_address)
- Contract deployments (NULL to_address): 126 (expected)

## Pipeline Health
- View compile: PASS
- Query performance: All queries completed within expected range with partition pruning
- Data freshness: 2026-04-14 (0 days behind) — OK

## Notes
- Sonic has zero label dim entries — 0.00% app coverage. The 58.9% category coverage is entirely driven by EOA fallback detection (is_simple_transfer logic).
- Very high EOA rate (58.9%) — the majority of Sonic transactions are simple token transfers, not contract interactions. This is the highest EOA rate of any chain validated.
- Near-perfect pricing (99.84%) with low gas costs ($0.000579 avg). Sonic is a cheap L1 environment.
- Lowest volume chain in this batch (1.3M/7d) — smallest ecosystem of the 10 chains validated.
