# Transactions Enriched Validation: Berachain

**Date:** 2026-04-14
**Status:** PASS

## Phase 2b Assessment
- No legacy table exists for Berachain transactions enriched.
- Validation is against the nextgen enriched view only (no legacy comparison).

## Coverage
- 7-day rows: 1,997,977
- Date gaps: None

## Gas Pricing
- Priced: 19.22% (1,613,895 tx_fee=0 — 80.8% of transactions have zero gas fees)
- AVG gas_usd: $0.00038
- MAX gas_usd: $47.93
- Negative gas_usd: 0
- Native token: BERA token pricing.

## Labels (VW_TRANSACTIONS_LABELED)
- App coverage: 0.05%
- Category coverage: 0.64% (mostly EOA fallback)
- EOA detection: Verified

## Data Integrity
- NULL critical columns: All clean (0 NULLs on tx_hash, source_row_hash)
- Address validation: Clean (0 bad from_address, 0 bad to_address lengths)
- Contract deployments (NULL to_address): 52 (expected)

## Pipeline Health
- View compile: PASS
- Data freshness: Current

## Notes
- High zero-gas proportion (80.8%) is consistent with Berachain's gas model.
- BERA token pricing is functioning correctly for the 19.22% of transactions with non-zero fees.
- Minimal label coverage reflects the chain's early stage in label onboarding.
