# Token Transfers Validation: Unichain

## Revision History
| Date | Status | Notes |
|------|--------|-------|
| 2026-03-29 | PASS | Full re-validation (pipeline + legacy comparison) |
| 2026-03-27 | PASS | Re-validated after classification refactor + full refresh all 26 chains |
| 2026-03-25 | PASS | Initial validation |

**Date:** 2026-03-29
**Status:** PASS

## Coverage
- Date range: 2024-11-05 to 2026-03-26 (499 days)
- Total rows: 169,835,464
- Date gaps: 8 days (upstream source gaps)

## Extraction Quality (3-day window: 200,262 rows)
- Transfer categories: transfer 98.28%, mint 1.58%, burn 0.15%
- NULL from_address: 4,512, NULL to_address: 4,512, NULL amount_raw: 4,512

## Pricing (from VW_TOKEN_TRANSFERS_ENRICHED)
- Priced: 91.87% (183,990 / 200,262)
- Distinct symbols: 23

## Data Integrity
- NULL critical columns: from_address: 4,512, to_address: 4,512, amount_raw: 4,512 (nonstandard event extraction failures)
- Duplicates: 0
- Orphan rows: 0

## Metadata
- Recency watermark: 2026-03-26 14:15:17
- Last synced: 2026-03-27 10:22:59

## Legacy Comparison
- Token transfers core: **PASS** (amount_raw, contract_address, from_address, to_address, block_timestamp)
- Stablecoin tests: N/A (no legacy stablecoin table)
