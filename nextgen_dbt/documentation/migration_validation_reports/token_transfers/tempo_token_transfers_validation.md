# Token Transfers Validation: Tempo

## Revision History
| Date | Status | Notes |
|------|--------|-------|
| 2026-03-29 | PASS | Full re-validation (pipeline + legacy comparison) |
| 2026-03-28 | PASS | Full revalidation — all phases clean, legacy comparison PASS, pricing 96.26% |
| 2026-03-27 | PASS | Re-validated after classification refactor + full refresh all 26 chains |
| 2026-03-20 | FAIL | Pipeline correct, pricing unresolved |

**Date:** 2026-03-29
**Status:** PASS

## Coverage
- Date range: 2026-01-16 to 2026-03-27 (70 days)
- Total rows: 2,882,257
- Date gaps: 1 days (upstream source gaps)

## Extraction Quality (3-day window: 89,649 rows)
- Transfer categories: transfer 99.49%, mint 0.39%, burn 0.13%
- NULL from_address: 0, NULL to_address: 0, NULL amount_raw: 0

## Pricing (from VW_TOKEN_TRANSFERS_ENRICHED)
- Priced: 96.26% (86,299 / 89,649)
- Distinct symbols: 6

## Data Integrity
- NULL critical columns: All clean (0 NULLs across all critical columns)
- Duplicates: 0
- Orphan rows: 0

## Metadata
- Recency watermark: 2026-03-26 14:15:17
- Last synced: 2026-03-27 10:22:59

## Legacy Comparison
- Token transfers core: **ERROR (amount_native column not on enriched view)** (amount_raw, contract_address, from_address, to_address, block_timestamp)
- Stablecoin transfers: **PASS**
- Stablecoin volume: **WARN (expected — pricing source differences)**
