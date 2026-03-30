# Token Transfers Validation: Plasma

## Revision History
| Date | Status | Notes |
|------|--------|-------|
| 2026-03-29 | PASS | Full re-validation (pipeline + legacy comparison) |
| 2026-03-27 | PASS | Re-validated (Phases 1,2,4,5). Exact row parity (753M), 201 dates, 0 gaps, 5 NULL from/to/amount (ABI collision), 0 dupes. Watermark current. |
| 2026-03-27 | PASS | Re-validated after classification refactor + full refresh all 26 chains |
| 2026-03-25 | PASS | Initial validation |

**Date:** 2026-03-29
**Status:** PASS

## Coverage
- Date range: 2025-09-08 to 2026-03-27 (201 days)
- Total rows: 753,450,350
- Date gaps: None

## Extraction Quality (3-day window: 363,487 rows)
- Transfer categories: transfer 95.77%, mint 2.96%, burn 1.28%
- NULL from_address: 1, NULL to_address: 1, NULL amount_raw: 1

## Pricing (from VW_TOKEN_TRANSFERS_ENRICHED)
- Priced: 90.79% (330,028 / 363,487)
- Distinct symbols: 25

## Data Integrity
- NULL critical columns: from_address: 1, to_address: 1, amount_raw: 1 (nonstandard event extraction failures)
- Duplicates: 0
- Orphan rows: 0

## Metadata
- Recency watermark: 2026-03-26 14:15:17
- Last synced: 2026-03-27 10:22:59

## Legacy Comparison
- Token transfers core: **PASS** (amount_raw, contract_address, from_address, to_address, block_timestamp)
- Stablecoin transfers: **FAIL (amount_native decimal source diff)**
- Stablecoin volume: **WARN (expected — pricing source differences)**
