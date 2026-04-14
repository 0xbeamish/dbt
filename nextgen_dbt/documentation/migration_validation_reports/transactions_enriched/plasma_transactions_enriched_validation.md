# Transactions Enriched Validation: Plasma

**Date:** 2026-04-14
**Status:** PASS

## Phase 2b Assessment
- No legacy table exists for Plasma transactions enriched.
- Validation is against the nextgen enriched view only (no legacy comparison).

## Coverage
- 7-day rows: 3,511,487
- Date gaps: None

## Gas Pricing
- Priced: 70.78% (1,025,991 tx_fee=0 — 29.2% of transactions have zero gas fees)
- AVG gas_usd: $0.0001
- MEDIAN gas_usd: $0.0000016
- MAX gas_usd: $13.48
- Negative gas_usd: 0

## Labels (VW_TRANSACTIONS_LABELED)
- App coverage: 0.00%
- Category coverage: 2.43% (all EOA fallback)
- EOA detection: Verified

## Data Integrity
- NULL critical columns: All clean (0 NULLs on tx_hash, source_row_hash)
- Address validation: Clean (0 bad from_address, 0 bad to_address lengths)
- Contract deployments (NULL to_address): 126 (expected)

## Pipeline Health
- View compile: PASS
- Data freshness: Current

## Notes
- 70.8% priced is the lowest of non-sponsorship chains. The 29% zero-gas proportion is high but does not indicate a pricing failure.
- Zero app label coverage reflects the chain's early stage in label onboarding.
