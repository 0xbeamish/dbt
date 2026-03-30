# Token Transfers Validation: Zksync

## Revision History
| Date | Status | Notes |
|------|--------|-------|
| 2026-03-29 | PASS | Full re-validation (pipeline + legacy comparison) |
| 2026-03-27 | PASS | Re-validated with full phase suite (Phases 1/2/4/5). Added full history coverage, watermark tracking, detailed NULL analysis |
| 2026-03-27 | PASS | Initial validation after classification refactor + full refresh all 26 chains |

**Date:** 2026-03-29
**Status:** PASS

## Coverage
- Date range: 2023-02-15 to 2026-03-27 (1137 days)
- Total rows: 2,166,686,712
- Date gaps: None

## Extraction Quality (3-day window: 151,357 rows)
- Transfer categories: transfer 96.55%, mint 1.82%, burn 1.63%
- NULL from_address: 920, NULL to_address: 920, NULL amount_raw: 920

## Pricing (from VW_TOKEN_TRANSFERS_ENRICHED)
- Priced: 20.5% (31,032 / 151,357)
- Distinct symbols: 38

## Data Integrity
- NULL critical columns: from_address: 920, to_address: 920, amount_raw: 920 (nonstandard event extraction failures)
- Duplicates: 0
- Orphan rows: 0

## Metadata
- Recency watermark: 2026-03-26 14:15:17
- Last synced: 2026-03-27 10:22:59

## Legacy Comparison
- Legacy token_transfers table: not found (chain has no legacy pipeline)
- compare_to_legacy test: N/A
- Stablecoin tests: N/A
