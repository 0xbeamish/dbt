# Token Transfers Validation: Abstract

## Revision History
| Date | Status | Notes |
|------|--------|-------|
| 2026-03-29 | PASS | Full re-validation (pipeline + legacy comparison) |
| 2026-03-27 | PASS | Re-validated (Phases 1,2,4,5). Exact row parity (644M), 513 dates, 0 gaps, 0 NULLs, 0 dupes. Watermark current. |
| 2026-03-27 | PASS | Re-validated after classification refactor + full refresh all 26 chains |
| 2026-03-25 | PASS | Initial validation |

**Date:** 2026-03-29
**Status:** PASS

## Coverage
- Date range: 2024-10-30 to 2026-03-26 (513 days)
- Total rows: 643,632,924
- Date gaps: None

## Extraction Quality (3-day window: 1,221,212 rows)
- Transfer categories: transfer 99.62%, mint 0.27%, burn 0.11%
- NULL from_address: 0, NULL to_address: 0, NULL amount_raw: 0

## Pricing (from VW_TOKEN_TRANSFERS_ENRICHED)
- Priced: 4.46% (54,474 / 1,221,212)
- Distinct symbols: 44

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
