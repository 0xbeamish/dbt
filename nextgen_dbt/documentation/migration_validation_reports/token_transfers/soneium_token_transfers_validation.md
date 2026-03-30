# Token Transfers Validation: Soneium

## Revision History
| Date | Status | Notes |
|------|--------|-------|
| 2026-03-29 | PASS | Full re-validation (pipeline + legacy comparison) |
| 2026-03-27 | PASS | Initial validation — full phase coverage |

**Date:** 2026-03-29
**Status:** PASS

## Coverage
- Date range: 2024-12-03 to 2026-03-26 (460 days)
- Total rows: 417,714,672
- Date gaps: 19 days (upstream source gaps)

## Extraction Quality (3-day window: 402,012 rows)
- Transfer categories: transfer 86.44%, mint 7.68%, burn 5.88%
- NULL from_address: 0, NULL to_address: 0, NULL amount_raw: 0

## Pricing (from VW_TOKEN_TRANSFERS_ENRICHED)
- Priced: 84.74% (340,654 / 402,012)
- Distinct symbols: 26

## Data Integrity
- NULL critical columns: All clean (0 NULLs across all critical columns)
- Duplicates: 0
- Orphan rows: 0

## Metadata
- Recency watermark: 2026-03-26 14:15:17
- Last synced: 2026-03-27 10:22:59

## Legacy Comparison
- Legacy token_transfers table: not found (chain has no legacy pipeline)
- compare_to_legacy test: N/A
- Stablecoin tests: N/A
