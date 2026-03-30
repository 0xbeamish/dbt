# Token Transfers Validation: Celo

## Revision History
| Date | Status | Notes |
|------|--------|-------|
| 2026-03-29 | PASS | Full re-validation (pipeline + legacy comparison) |
| 2026-03-27 | PASS | Re-validated with full phase suite (Phases 1/2/4/5). Added full history coverage, watermark tracking, detailed NULL analysis |
| 2026-03-27 | PASS | Initial validation after classification refactor + full refresh all 26 chains |

**Date:** 2026-03-29
**Status:** PASS

## Coverage
- Date range: 2020-04-22 to 2026-03-26 (2155 days)
- Total rows: 3,429,054,529
- Date gaps: 10 days (upstream source gaps)

## Extraction Quality (3-day window: 9,122,185 rows)
- Transfer categories: transfer 98.15%, mint 1.16%, burn 0.70%
- NULL from_address: 70, NULL to_address: 70, NULL amount_raw: 70

## Pricing (from VW_TOKEN_TRANSFERS_ENRICHED)
- Priced: 98.22% (8,960,128 / 9,122,185)
- Distinct symbols: 42

## Data Integrity
- NULL critical columns: from_address: 70, to_address: 70, amount_raw: 70 (nonstandard event extraction failures)
- Duplicates: 0
- Orphan rows: 0

## Metadata
- Recency watermark: 2026-03-26 14:15:17
- Last synced: 2026-03-27 10:22:59

## Legacy Comparison
- Token transfers core: **PASS** (amount_raw, contract_address, from_address, to_address, block_timestamp)
- Stablecoin transfers: **FAIL (amount_native decimal source diff)**
- Stablecoin volume: **WARN (expected — pricing source differences)**
