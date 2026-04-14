# Transactions Enriched Validation: Ink

**Date:** 2026-04-14
**Status:** PASS

## Phase 2b Assessment
- No legacy table exists for Ink transactions enriched.
- Validation is against the nextgen enriched view only (no legacy comparison).

## Coverage
- 7-day rows: 2,816,611
- Date gaps: None

## Gas Pricing
- Priced: 2.25% (2,753,180 tx_fee=0 — 97.7% of transactions have zero gas fees)
- AVG gas_usd: $0.00063
- MAX gas_usd: $76.96
- Negative gas_usd: 0
- Root cause for low pricing: Gas sponsorship model.

## Labels (VW_TRANSACTIONS_LABELED)
- App coverage: 0.02%
- Category coverage: 0.35% (mostly EOA fallback)
- EOA detection: Verified

## Data Integrity
- NULL critical columns: All clean (0 NULLs on tx_hash, source_row_hash)
- Address validation: Clean (0 bad from_address, 0 bad to_address lengths)
- Contract deployments (NULL to_address): 9,253 (high for chain size — active deployment chain)

## Pipeline Health
- View compile: PASS
- Data freshness: Current

## Notes
- Ink uses a gas sponsorship model where 97.7% of transactions have zero gas fees, resulting in only 2.25% priced. This is expected behavior.
- The high deployment count (9,253) relative to chain size indicates Ink is an active contract deployment chain.
- Minimal label coverage reflects the chain's early stage in label onboarding.
