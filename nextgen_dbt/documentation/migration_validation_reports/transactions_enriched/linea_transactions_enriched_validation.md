# Transactions Enriched Validation: Linea

**Date:** 2026-04-14
**Status:** PASS

## Phase 2b Assessment
- No legacy table exists for Linea transactions enriched.
- Validation is against the nextgen enriched view only (no legacy comparison).

## Coverage
- 7-day rows: 191,783
- Date gaps: None

## Gas Pricing
- Priced: 100.00% (0 tx_fee=0)
- AVG gas_usd: $0.042
- MEDIAN gas_usd: $0.013
- MAX gas_usd: $88.67
- Negative gas_usd: 0
- Native token: ETH pricing via L2 gas token.

## Labels (VW_TRANSACTIONS_LABELED)
- App coverage: 2.83%
- Category coverage: 10.06%
- EOA coverage: 7.23%

## Data Integrity
- NULL critical columns: All clean (0 NULLs on tx_hash, source_row_hash)
- Address validation: Clean (0 bad from_address, 0 bad to_address lengths)
- Contract deployments (NULL to_address): 79 (expected)

## Pipeline Health
- View compile: PASS
- Data freshness: Current

## Notes
- Linea is fully priced (100%) using ETH as the L2 gas token. No pricing gaps.
- Decent EOA coverage at 7.23% and category coverage at 10.06%, the strongest label coverage in this batch of 12 chains.
- Small but healthy chain with consistent data quality.
