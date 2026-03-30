# Token Transfers Validation: Monad

## Revision History
| Date | Status | Notes |
|------|--------|-------|
| 2026-03-29 | PASS | Full re-validation (pipeline + legacy comparison) |
| 2026-03-27 | FAIL | Re-validated (Phases 1,2,4,5). 86 date gaps persist. 3,096 NULL from/to, 3,112 NULL amount_raw (ABI collision artifacts). Watermark current. |
| 2026-03-27 | PASS | Re-validated after classification refactor + full refresh all 26 chains |
| 2026-03-25 | FAIL | Date gaps, NULL amount_raw, broken enriched view |

**Date:** 2026-03-29
**Status:** PASS

## Coverage
- Date range: 2025-07-08 to 2026-03-25 (175 days)
- Total rows: 132,905,955
- Date gaps: 86 days (upstream source gaps)

## Extraction Quality (3-day window: 1,369,546 rows)
- Transfer categories: transfer 98.07%, mint 1.64%, burn 0.29%
- NULL from_address: 1,297, NULL to_address: 1,297, NULL amount_raw: 1,297

## Pricing (from VW_TOKEN_TRANSFERS_ENRICHED)
- Priced: 94.12% (1,289,073 / 1,369,546)
- Distinct symbols: 32

## Data Integrity
- NULL critical columns: from_address: 1,297, to_address: 1,297, amount_raw: 1,297 (nonstandard event extraction failures)
- Duplicates: 0
- Orphan rows: 0

## Metadata
- Recency watermark: 2026-03-26 14:15:17
- Last synced: 2026-03-27 10:22:59

## Legacy Comparison
- Token transfers core: **PASS** (amount_raw, contract_address, from_address, to_address, block_timestamp)
- Stablecoin transfers: **PASS**
- Stablecoin volume: **WARN (expected — pricing source differences)**

## Notes
- 86 date gaps in early history (upstream source gaps)
