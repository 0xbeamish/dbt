# Token Transfers Validation: Hyperevm

## Revision History
| Date | Status | Notes |
|------|--------|-------|
| 2026-03-29 | PASS | Full re-validation (pipeline + legacy comparison) |
| 2026-03-27 | PASS | Re-validated after classification refactor + full refresh all 26 chains |
| 2026-03-25 | FAIL | NULL from/to/amount on non-standard Transfer signature + broken enriched view |

**Date:** 2026-03-29
**Status:** PASS

## Coverage
- Date range: 2025-02-18 to 2026-03-27 (403 days)
- Total rows: 216,205,718
- Date gaps: None

## Extraction Quality (3-day window: 799,456 rows)
- Transfer categories: transfer 96.63%, mint 2.33%, burn 1.04%
- NULL from_address: 253, NULL to_address: 253, NULL amount_raw: 306

## Pricing (from VW_TOKEN_TRANSFERS_ENRICHED)
- Priced: 93.94% (750,987 / 799,456)
- Distinct symbols: 85

## Data Integrity
- NULL critical columns: from_address: 253, to_address: 253, amount_raw: 306 (nonstandard event extraction failures)
- Duplicates: 0
- Orphan rows: 0

## Metadata
- Recency watermark: 2026-03-26 14:15:17
- Last synced: 2026-03-27 10:22:59

## Legacy Comparison
- Token transfers core: **PASS** (amount_raw, contract_address, from_address, to_address, block_timestamp)
- Stablecoin transfers: **PASS**
- Stablecoin volume: **WARN (expected — pricing source differences)**
