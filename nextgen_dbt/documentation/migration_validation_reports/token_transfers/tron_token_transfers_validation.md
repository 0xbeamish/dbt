# Token Transfers Validation: Tron

## Revision History
| Date | Status | Notes |
|------|--------|-------|
| 2026-03-29 | PASS | Full re-validation (pipeline + legacy comparison) |
| 2026-03-27 | PASS | Re-validated with full phase suite (Phases 1/2/4/5). Added full history coverage, watermark tracking |
| 2026-03-27 | PASS | Initial validation after classification refactor + full refresh all 26 chains |

**Date:** 2026-03-29
**Status:** PASS

## Coverage
- Date range: 2018-10-11 to 2026-03-25 (2717 days)
- Total rows: 3,698,659,061
- Date gaps: 6 days (upstream source gaps)

## Extraction Quality (3-day window: 223,961 rows)
- Transfer categories: transfer 99.95%, mint 0.01%, burn 0.04%
- NULL from_address: 0, NULL to_address: 0, NULL amount_raw: 0

## Pricing (from VW_TOKEN_TRANSFERS_ENRICHED)
- Priced: 0.0% (0 / 223,961)
- Distinct symbols: 0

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
- Note: Tron stablecoins excluded — Base58 address format needs hex conversion
