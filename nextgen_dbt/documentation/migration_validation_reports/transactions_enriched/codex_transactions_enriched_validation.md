# Transactions Enriched Validation: Codex

**Date:** 2026-04-14
**Status:** PASS

## Phase 2b Assessment
- No legacy table exists for Codex transactions enriched.
- Validation is against the nextgen enriched view only (no legacy comparison).

## Coverage
- 7-day rows: 230,402
- Date gaps: None

## Gas Pricing
- Priced: 0.01% (230,370 tx_fee=0 — 99.99% of transactions have zero gas fees)
- AVG gas_usd: $0.000013
- MAX gas_usd: $0.13
- Negative gas_usd: 0
- Root cause for low pricing: Near-total gas sponsorship.

## Labels (VW_TRANSACTIONS_LABELED)
- App coverage: 0.00%
- Category coverage: 0.00%
- EOA coverage: 0.00%
- Zero label coverage entirely.

## Data Integrity
- NULL critical columns: All clean (0 NULLs on tx_hash, source_row_hash)
- Address validation: Clean (0 bad from_address, 0 bad to_address lengths)
- Contract deployments (NULL to_address): 0

## Pipeline Health
- View compile: PASS
- Data freshness: Current

## Notes
- Codex is a gas sponsorship chain with near-total zero-gas transactions (99.99%). Only 0.01% of transactions are priced. This is expected behavior.
- Zero deployments and zero label coverage reflect minimal activity and early-stage chain onboarding.
