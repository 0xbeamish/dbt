# Token Transfers Validation: Polygon

## Revision History
| Date | Status | Notes |
|------|--------|-------|
| 2026-03-29 | PASS | Full re-validation (pipeline + legacy comparison) |

**Date:** 2026-03-29
**Status:** PASS

## Coverage
- Date range: 2020-05-30 to 2026-03-27 (2104 days)
- Total rows: 9,922,691,145
- Date gaps: 24 days (upstream source gaps)

## Extraction Quality (3-day window: 65,001,642 rows)
- Transfer categories: transfer 97.02%, mint 2.23%, burn 0.75%
- NULL from_address: 2,298, NULL to_address: 2,292, NULL amount_raw: 2,301

## Pricing (from VW_TOKEN_TRANSFERS_ENRICHED)
- Priced: 84.93% (55,202,785 / 65,001,642)
- Distinct symbols: 570

## Data Integrity
- NULL critical columns: from_address: 2,298, to_address: 2,292, amount_raw: 2,301 (nonstandard event extraction failures)
- Duplicates: 0
- Orphan rows: 0

## Metadata
- Recency watermark: 2026-03-26 14:15:17
- Last synced: 2026-03-27 10:22:59

## Legacy Comparison
- Token transfers core: **N/A** — `FACT_POLYGON_TOKEN_TRANSFERS` never existed in legacy. Test in schema.yml should be removed.
- Stablecoin transfers: **FAIL (amount_native decimal source diff)**
- Stablecoin volume: **WARN (expected — pricing source differences)**
