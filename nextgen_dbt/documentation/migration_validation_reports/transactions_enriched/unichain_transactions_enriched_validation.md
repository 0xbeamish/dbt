# Transactions Enriched Validation: Unichain

**Date:** 2026-04-14
**Status:** PASS

## Phase 2b Assessment
- No legacy table exists for Unichain transactions enriched.
- Validation is against the nextgen enriched view only (no legacy comparison).

## Coverage
- 7-day rows: 3,705,220
- Date gaps: None

## Gas Pricing
- Priced: 1.10% (3,664,312 tx_fee=0 — 98.9% of transactions have zero gas fees)
- AVG gas_usd: $0.000075
- MAX gas_usd: $2.04
- Negative gas_usd: 0
- Root cause for low pricing: Gas sponsorship model.

## Labels (VW_TRANSACTIONS_LABELED)
- App coverage: 0.00%
- Category coverage: 0.13% (EOA fallback)
- EOA detection: Verified

## Data Integrity
- NULL critical columns: All clean (0 NULLs on tx_hash, source_row_hash)
- Address validation: Clean (0 bad from_address, 0 bad to_address lengths)
- Contract deployments (NULL to_address): 319 (expected)

## Pipeline Health
- View compile: PASS
- Data freshness: Current

## Notes
- Unichain uses a gas sponsorship model where 98.9% of transactions have zero gas fees, resulting in only 1.10% priced. This is expected behavior.
- Minimal label coverage reflects the chain's early stage in label onboarding.
