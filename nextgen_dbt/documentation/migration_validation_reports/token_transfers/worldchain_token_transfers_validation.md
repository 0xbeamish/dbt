# Token Transfers Validation: Worldchain

## Revision History
| Date | Status | Notes |
|------|--------|-------|
| 2026-03-29 | PASS | Full re-validation (pipeline + legacy comparison) |
| 2026-03-27 | PASS | Re-validated with full phase suite (Phases 1/2/4/5). Added full history coverage, watermark tracking, detailed NULL analysis |
| 2026-03-27 | PASS | Initial validation after classification refactor + full refresh all 26 chains |

**Date:** 2026-03-29
**Status:** PASS

## Coverage
- Date range: 2024-07-24 to 2026-03-27 (595 days)
- Total rows: 2,145,624,074
- Date gaps: 17 days (upstream source gaps)

## Extraction Quality (3-day window: 6,208,826 rows)
- Transfer categories: transfer 88.49%, mint 11.22%, burn 0.29%
- NULL from_address: 24, NULL to_address: 24, NULL amount_raw: 26

## Pricing (from VW_TOKEN_TRANSFERS_ENRICHED)
- Priced: 48.48% (3,010,055 / 6,208,826)
- Distinct symbols: 23

## Data Integrity
- NULL critical columns: from_address: 24, to_address: 24, amount_raw: 26 (nonstandard event extraction failures)
- Duplicates: 0
- Orphan rows: 0

## Metadata
- Recency watermark: 2026-03-26 14:15:17
- Last synced: 2026-03-27 10:22:59

## Legacy Comparison
- Legacy token_transfers table: not found (chain has no legacy pipeline)
- compare_to_legacy test: N/A
- Stablecoin tests: N/A
