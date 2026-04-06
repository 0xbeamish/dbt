# Token Transfers Validation: HyperEVM

## Revision History
| Date | Status | Notes |
|------|--------|-------|
| 2026-04-05 | PASS | Post-detection grain refactor (PR #3601) revalidation + 6-day backfill |
| 2026-03-29 | PASS | Full re-validation (pipeline + legacy comparison) |
| 2026-03-27 | PASS | Re-validated after classification refactor + full refresh all 26 chains |
| 2026-03-25 | FAIL | NULL from/to/amount on non-standard Transfer signature + broken enriched view |

**Date:** 2026-04-05
**Status:** PASS
**Context:** Post-detection grain refactor (PR #3601) revalidation + 6-day backfill

## Coverage
- Date range: 2025-02-18 to 2026-04-05 (412 days)
- Total rows: 219.4M transfers / 218.9M upstream token_transfer events (+511K historical)
- Extraction filter rate: 100%
- Date gaps: None

## Extraction Quality
- Transfer categories: transfer 95.29%, mint 3.21%, burn 1.49%
- Event types: erc20_transfer 100%

## Pricing
- Priced: 79.69% (716K priced / 898K total)
- Distinct symbols: 90
- Top tokens: USDC ($652M), WHYPE ($289M), USDT0 ($186M)
- Anomalies: No negatives, max USD $15.8M

## Data Integrity
- NULL critical columns: 15 null amount_raw
- Duplicates: 0
- Orphan rows: 0
- Address validation: Clean

## Metadata
- Recency watermark: 2026-04-04 20:04:49
- Last synced: 2026-04-05 09:16:23

## Notes
15 null amount_raw rows are negligible relative to 219.4M total. Pricing dropped from 93.94% (3-day window) to 79.69% (full history) due to long-tail unpriced tokens in historical data.
