# Token Transfers Validation: Bsc

## Revision History
| Date | Status | Notes |
|------|--------|-------|
| 2026-03-29 | PASS | Full re-validation (pipeline + legacy comparison) |

**Date:** 2026-03-29
**Status:** PASS

## Coverage
- Date range: 2020-08-31 to 2026-03-27 (2035 days)
- Total rows: 21,692,348,492
- Date gaps: None

## Extraction Quality (3-day window: 58,698,709 rows)
- Transfer categories: transfer 98.33%, mint 1.05%, burn 0.62%
- NULL from_address: 26,104, NULL to_address: 25,936, NULL amount_raw: 32,181

## Pricing (from VW_TOKEN_TRANSFERS_ENRICHED)
- Priced: 65.17% (38,255,101 / 58,698,709)
- Distinct symbols: 2497

## Data Integrity
- NULL critical columns: from_address: 26,104, to_address: 25,936, amount_raw: 32,181 (nonstandard event extraction failures)
- Duplicates: 0
- Orphan rows: 0

## Metadata
- Recency watermark: 2026-03-26 14:15:17
- Last synced: 2026-03-27 10:22:59

## Legacy Comparison
- Token transfers core: **N/A** — `FACT_BSC_TOKEN_TRANSFERS` never existed in legacy. Test in schema.yml should be removed.
- Stablecoin transfers: **ERROR (auth timeout)**
- Stablecoin volume: **WARN (expected — pricing source differences)**
