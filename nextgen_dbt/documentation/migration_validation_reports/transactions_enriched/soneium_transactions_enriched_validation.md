# Transactions Enriched Validation: Soneium

**Date:** 2026-04-14
**Status:** PASS

## Phase 2b Assessment
- No legacy table exists for Soneium transactions enriched.
- Validation is against the nextgen enriched view only (no legacy comparison).

## Coverage
- 7-day rows: 5,408,734
- Date gaps: None

## Gas Pricing
- Priced: 0.53% (5,380,275 tx_fee=0 — 99.5% of transactions have zero gas fees)
- AVG gas_usd: $0.000026
- MAX gas_usd: $5.79
- Negative gas_usd: 0
- Root cause for low pricing: Gas sponsorship model similar to Worldchain. Near-zero pricing is correct behavior, not a view bug.

## Labels (VW_TRANSACTIONS_LABELED)
- App coverage: 0.00%
- Category coverage: 0.57% (all EOA fallback)
- EOA detection: Verified

## Data Integrity
- NULL critical columns: All clean (0 NULLs on tx_hash, source_row_hash)
- Address validation: Clean (0 bad from_address, 0 bad to_address lengths)
- Contract deployments (NULL to_address): 8,018 (expected)

## Pipeline Health
- View compile: PASS
- Data freshness: Current

## Notes
- Soneium uses a gas sponsorship model where 99.5% of transactions have zero gas fees, resulting in only 0.53% of transactions being priced. This is expected behavior.
- Zero app label coverage reflects the chain's early stage in label onboarding.
