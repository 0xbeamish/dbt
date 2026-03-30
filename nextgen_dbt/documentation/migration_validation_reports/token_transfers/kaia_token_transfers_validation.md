# Token Transfers Validation: Kaia

## Revision History
| Date | Status | Notes |
|------|--------|-------|
| 2026-03-29 | PASS | Full re-validation (pipeline + legacy comparison) |
| 2026-03-27 | PASS | Initial validation — full phase coverage |

**Date:** 2026-03-29
**Status:** PASS

## Coverage
- Date range: 2019-06-28 to 2026-03-27 (2463 days)
- Total rows: 1,011,997,116
- Date gaps: 2 days (upstream source gaps)

## Extraction Quality (3-day window: 194,542 rows)
- Transfer categories: transfer 95.96%, mint 3.25%, burn 0.79%
- NULL from_address: 0, NULL to_address: 0, NULL amount_raw: 0

## Pricing (from VW_TOKEN_TRANSFERS_ENRICHED)
- Priced: 39.53% (76,903 / 194,542)
- Distinct symbols: 3

## Data Integrity
- NULL critical columns: All clean (0 NULLs across all critical columns)
- Duplicates: 0
- Orphan rows: 0

## Metadata
- Recency watermark: 2026-03-26 14:15:17
- Last synced: 2026-03-27 10:22:59

## Legacy Comparison
- Token transfers core: **PASS** (amount_raw, contract_address, from_address, to_address, block_timestamp)
- Stablecoin transfers: **PASS**
- Stablecoin volume: **WARN (expected — pricing source differences)**
