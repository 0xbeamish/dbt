# Transactions Enriched Validation: zkSync

**Date:** 2026-04-14
**Status:** PASS

## Phase 2b Assessment
- No legacy table exists for zkSync transactions enriched.
- Validation is against the nextgen enriched view only (no legacy comparison).

## Coverage
- 7-day rows: 120,088
- Date gaps: None

## Gas Pricing
- Priced: 100.00% (0 tx_fee=0)
- AVG gas_usd: $0.033
- MEDIAN gas_usd: $0.015
- MAX gas_usd: $15.91
- Negative gas_usd: 0
- Native token: ETH pricing via L2 gas token.

## Labels (VW_TRANSACTIONS_LABELED)
- App coverage: 0.00%
- Category coverage: 17.98% (all from EOA fallback — 17.98% EOA)
- EOA coverage: 17.98%

## Data Integrity
- NULL critical columns: All clean (0 NULLs on tx_hash, source_row_hash)
- Address validation: Clean (0 bad from_address, 0 bad to_address lengths)
- Contract deployments (NULL to_address): 41 (expected)

## Pipeline Health
- View compile: PASS
- Data freshness: Current

## Notes
- zkSync is fully priced (100%) using ETH as the L2 gas token. No pricing gaps.
- Zero app labels but decent EOA detection at 17.98%, which accounts for all category coverage.
- Small chain volume (120K/7d) but clean data quality throughout.
