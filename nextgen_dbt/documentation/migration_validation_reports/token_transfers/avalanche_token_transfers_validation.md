# Token Transfers Validation: Avalanche

## Revision History
| Date | Status | Notes |
|------|--------|-------|
| 2026-03-29 | PASS | Full re-validation (pipeline + legacy comparison) |
| 2026-03-27 | PASS | Initial validation — full phase coverage |

**Date:** 2026-03-29
**Status:** PASS

## Coverage
- Date range: 2020-10-01 to 2026-03-26 (1925 days)
- Total rows: 1,224,952,251
- Date gaps: 78 days (upstream source gaps)

## Extraction Quality (3-day window: 2,976,653 rows)
- Transfer categories: transfer 88.67%, mint 10.86%, burn 0.46%
- NULL from_address: 5,212, NULL to_address: 5,212, NULL amount_raw: 5,212

## Pricing (from VW_TOKEN_TRANSFERS_ENRICHED)
- Priced: 95.97% (2,856,583 / 2,976,653)
- Distinct symbols: 287

## Data Integrity
- NULL critical columns: from_address: 5,212, to_address: 5,212, amount_raw: 5,212 (nonstandard event extraction failures)
- Duplicates: 0
- Orphan rows: 0

## Metadata
- Recency watermark: 2026-03-26 14:15:17
- Last synced: 2026-03-27 10:22:59

## Legacy Comparison
- Token transfers core: **PASS** (amount_raw, contract_address, from_address, to_address, block_timestamp)
- Stablecoin transfers: **FAIL (amount_native decimal source diff)**
- Stablecoin volume: **WARN (expected — pricing source differences)**
