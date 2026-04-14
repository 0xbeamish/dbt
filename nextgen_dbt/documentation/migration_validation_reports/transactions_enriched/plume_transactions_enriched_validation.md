# Transactions Enriched Validation: Plume

**Date:** 2026-04-14
**Status:** PASS

## Phase 2b Assessment
- No legacy table exists for Plume transactions enriched.
- Validation is against the nextgen enriched view only (no legacy comparison).

## Coverage
- 7-day rows: 3,175,096
- Date gaps: None

## Gas Pricing
- Priced: 50.20% (1,581,178 tx_fee=0 — 49.8% of transactions have zero gas fees)
- AVG gas_usd: $0.00014
- MEDIAN gas_usd: $0.00021
- MAX gas_usd: $0.16
- Negative gas_usd: 0

## Labels (VW_TRANSACTIONS_LABELED)
- App coverage: 0.00%
- Category coverage: 0.21% (EOA fallback)
- EOA detection: Verified

## Data Integrity
- NULL critical columns: All clean (0 NULLs on tx_hash, source_row_hash)
- Address validation: Clean (0 bad from_address, 0 bad to_address lengths)
- Contract deployments (NULL to_address): 9 (expected)

## Pipeline Health
- View compile: PASS
- Data freshness: Current

## Notes
- Roughly 50/50 split between priced and zero-gas transactions. This pattern is consistent with Plume's gas model.
- Minimal label coverage reflects the chain's early stage in label onboarding.
