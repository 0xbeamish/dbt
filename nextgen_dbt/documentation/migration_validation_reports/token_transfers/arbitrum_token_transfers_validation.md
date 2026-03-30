# Token Transfers Validation: Arbitrum

## Revision History
| Date | Status | Notes |
|------|--------|-------|
| 2026-03-29 | PASS | Full re-validation (pipeline + legacy comparison) |

**Date:** 2026-03-29
**Status:** PASS

## Coverage
- Date range: 2021-05-30 to 2026-03-26 (1745 days)
- Total rows: 2,862,293,718
- Date gaps: 17 days (upstream source gaps)

## Extraction Quality (3-day window: 4,212,830 rows)
- Transfer categories: transfer 94.22%, mint 2.89%, burn 2.89%
- NULL from_address: 21,545, NULL to_address: 21,545, NULL amount_raw: 21,553

## Pricing (from VW_TOKEN_TRANSFERS_ENRICHED)
- Priced: 88.0% (3,707,195 / 4,212,830)
- Distinct symbols: 399

## Data Integrity
- NULL critical columns: from_address: 21,545, to_address: 21,545, amount_raw: 21,553 (nonstandard event extraction failures)
- Duplicates: 0
- Orphan rows: 0

## Metadata
- Recency watermark: 2026-03-26 14:15:17
- Last synced: 2026-03-27 10:22:59

## Legacy Comparison
- Token transfers core: **PASS** (amount_raw, contract_address, from_address, to_address, block_timestamp)
- Stablecoin transfers: **FAIL (amount_native decimal source diff)**
- Stablecoin volume: **WARN (expected — pricing source differences)**
