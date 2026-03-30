# Token Transfers Validation: Plume

## Revision History
| Date | Status | Notes |
|------|--------|-------|
| 2026-03-29 | PASS | Full re-validation (pipeline + legacy comparison) |
| 2026-03-27 | PASS | Re-validated after classification refactor + full refresh all 26 chains |
| 2026-03-25 | PASS | Initial validation (with caveats on enriched view) |

**Date:** 2026-03-29
**Status:** PASS

## Coverage
- Date range: 2025-03-05 to 2026-03-27 (379 days)
- Total rows: 74,841,311
- Date gaps: 9 days (upstream source gaps)

## Extraction Quality (3-day window: 157,367 rows)
- Transfer categories: transfer 78.04%, mint 16.07%, burn 5.89%
- NULL from_address: 0, NULL to_address: 0, NULL amount_raw: 0

## Pricing (from VW_TOKEN_TRANSFERS_ENRICHED)
- Priced: 93.22% (146,702 / 157,367)
- Distinct symbols: 24

## Data Integrity
- NULL critical columns: All clean (0 NULLs across all critical columns)
- Duplicates: 0
- Orphan rows: 0

## Metadata
- Recency watermark: 2026-03-26 14:15:17
- Last synced: 2026-03-27 10:22:59

## Legacy Comparison
- Token transfers core: **PASS** (amount_raw, contract_address, from_address, to_address, block_timestamp)
- Stablecoin tests: N/A (no legacy stablecoin table)
