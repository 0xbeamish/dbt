# Transactions Enriched Validation: HyperEVM

**Date:** 2026-04-14
**Status:** PASS

## Phase 2b Assessment
- No legacy table exists for HyperEVM transactions enriched.
- Validation is against the nextgen enriched view only (no legacy comparison).

## Coverage
- 7-day rows: 1,481,367
- Date gaps: None

## Gas Pricing
- Priced: 98.13% (27,693 tx_fee=0 — 1.9% of transactions have zero gas fees)
- AVG gas_usd: $0.050
- MEDIAN gas_usd: $0.003
- MAX gas_usd: $432.69
- Negative gas_usd: 0
- Native token: HYPE token pricing.

## Labels (VW_TRANSACTIONS_LABELED)
- App coverage: 0.19%
- Category coverage: 1.99%
- EOA coverage: 1.81%

## Data Integrity
- NULL critical columns: All clean (0 NULLs on tx_hash, source_row_hash)
- Address validation: Clean (0 bad from_address, 0 bad to_address lengths)
- Contract deployments (NULL to_address): 2,467 (expected)

## Pipeline Health
- View compile: PASS
- Data freshness: Current

## Notes
- HyperEVM is well-priced at 98.13%, with the highest average gas_usd ($0.050) among this batch of 12 chains.
- HYPE token pricing is functioning correctly.
- The max gas_usd of $432.69 is legitimate and within expected bounds.
- Low but non-zero label coverage (1.99% category) indicates early-stage label onboarding.
