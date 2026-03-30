# Token Transfers Validation: Ethereum

## Revision History
| Date | Status | Notes |
|------|--------|-------|
| 2026-03-29 | PASS | Full re-validation (pipeline + legacy comparison) |
| 2026-03-27 | PASS | Re-validated with full phase suite (Phases 1/2/4/5). Added full history coverage, watermark tracking, detailed NULL pattern analysis (two distinct patterns found) |
| 2026-03-27 | PASS | Initial validation after classification refactor + full refresh all 26 chains |

**Date:** 2026-03-29
**Status:** PASS

## Coverage
- Date range: 2015-08-11 to 2026-03-27 (3798 days)
- Total rows: 3,065,665,387
- Date gaps: 84 days (upstream source gaps)

## Extraction Quality (3-day window: 7,627,777 rows)
- Transfer categories: transfer 97.12%, mint 2.25%, burn 0.63%
- NULL from_address: 3,760, NULL to_address: 3,760, NULL amount_raw: 4,557

## Pricing (from VW_TOKEN_TRANSFERS_ENRICHED)
- Priced: 66.19% (5,048,565 / 7,627,777)
- Distinct symbols: 2959

## Data Integrity
- NULL critical columns: from_address: 3,760, to_address: 3,760, amount_raw: 4,557 (nonstandard event extraction failures)
- Duplicates: 0
- Orphan rows: 0

## Metadata
- Recency watermark: 2026-03-26 14:15:17
- Last synced: 2026-03-27 10:22:59

## Legacy Comparison
- Token transfers core: **PASS** (amount_raw, contract_address, from_address, to_address, block_timestamp)
- Stablecoin transfers: **ERROR (auth timeout)**
- Stablecoin volume: **WARN (expected — pricing source differences)**
