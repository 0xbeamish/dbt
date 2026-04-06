# Token Transfers Validation: Soneium

## Revision History
| Date | Status | Notes |
|------|--------|-------|
| 2026-04-05 | PASS | Post-detection grain refactor (PR #3601) revalidation + 6-day backfill |
| 2026-03-29 | PASS | Full re-validation (pipeline + legacy comparison) |
| 2026-03-27 | PASS | Initial validation -- full phase coverage |

**Date:** 2026-04-05
**Status:** PASS
**Context:** Post-detection grain refactor (PR #3601) revalidation + 6-day backfill

## Coverage
- Date range: 2024-12-03 to 2026-04-04 (469 days)
- Total rows: 423.1M transfers / 423.1M upstream token_transfer events
- Extraction filter rate: 100% (perfect match)
- Date gaps: 19 (early Dec 2024 - Jan 2025)

## Extraction Quality
- Transfer categories: transfer 96.17%, mint 3.24%, burn 0.59%
- Event types: erc20_transfer 100%

## Pricing
- Priced: 84.55% (2.5M priced / 2.9M total)
- Distinct symbols: 26
- Top tokens: WETH ($5.7M), USDC.E ($3.5M), USDSC ($2.0M)
- Anomalies: No negatives, max USD $634K

## Data Integrity
- NULL critical columns: All clean
- Duplicates: 0
- Orphan rows: 0
- Address validation: Clean

## Metadata
- Recency watermark: 2026-04-04 20:04:49
- Last synced: 2026-04-05 09:16:23

## Notes
Perfect row match. The 19 early date gaps are from the chain's initial launch period (Dec 2024 - Jan 2025) and are expected. Good pricing coverage at 84.55%.
