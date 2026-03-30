# Token Transfers Validation: Sonic

## Revision History
| Date | Status | Notes |
|------|--------|-------|
| 2026-03-29 | PASS | Full re-validation (pipeline + legacy comparison) |
| 2026-03-27 | PASS | Initial validation — full phase coverage |

**Date:** 2026-03-29
**Status:** PASS

## Coverage
- Date range: 2024-12-05 to 2026-03-25 (476 days)
- Total rows: 401,116,829
- Date gaps: None

## Extraction Quality (3-day window: 47,233 rows)
- Transfer categories: transfer 92.57%, mint 4.09%, burn 3.34%
- NULL from_address: 79, NULL to_address: 79, NULL amount_raw: 79

## Pricing (from VW_TOKEN_TRANSFERS_ENRICHED)
- Priced: 86.76% (40,977 / 47,233)
- Distinct symbols: 63

## Data Integrity
- NULL critical columns: from_address: 79, to_address: 79, amount_raw: 79 (nonstandard event extraction failures)
- Duplicates: 0
- Orphan rows: 0

## Metadata
- Recency watermark: 2026-03-26 14:15:17
- Last synced: 2026-03-27 10:22:59

## Legacy Comparison
- Token transfers core: **PASS** (amount_raw, contract_address, from_address, to_address, block_timestamp)
- Stablecoin transfers: **PASS**
- Stablecoin volume: **WARN (expected — pricing source differences)**
