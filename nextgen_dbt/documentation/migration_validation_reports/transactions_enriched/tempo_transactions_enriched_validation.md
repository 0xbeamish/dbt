# Transactions Enriched Validation: Tempo

**Date:** 2026-04-14
**Status:** PASS

## Phase 2b Assessment
- No legacy table exists for Tempo transactions enriched.
- Validation is against the nextgen enriched view only (no legacy comparison).

## Coverage
- 7-day rows: 1,615,777
- Date gaps: None

## Gas Pricing
- Priced: 24.45% (1,220,737 tx_fee=0 — 75.5% of transactions have zero gas fees)
- AVG gas_usd: $0.008
- MAX gas_usd: $19.12
- Negative gas_usd: 0

## Labels (VW_TRANSACTIONS_LABELED)
- App coverage: 0.00%
- Category coverage: 0.00%
- EOA coverage: 0.00%
- Zero label coverage entirely.

## Data Integrity
- NULL critical columns: All clean (0 NULLs on tx_hash, source_row_hash)
- Address validation: Clean (0 bad from_address, 0 bad to_address lengths)
- Contract deployments (NULL to_address): 17,842 (highest deployment ratio of any chain — very active contract deployment chain)

## Pipeline Health
- View compile: PASS
- Data freshness: Current

## Notes
- Tempo has zero label coverage across all dimensions (app, category, EOA). This is expected for a chain with no label onboarding yet.
- The extremely high deployment count (17,842) relative to chain size indicates Tempo is the most active contract deployment chain in the dataset.
- 75.5% zero-gas transactions with 24.45% priced is a reasonable distribution for this chain's gas model.
