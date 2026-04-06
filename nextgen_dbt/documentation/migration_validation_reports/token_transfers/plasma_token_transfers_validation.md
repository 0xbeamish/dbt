# Token Transfers Validation: Plasma

## Revision History
| Date | Status | Notes |
|------|--------|-------|
| 2026-04-05 | WARN | 0.48% pricing coverage -- dominated by unpriced tokens |
| 2026-03-29 | PASS | Full re-validation (pipeline + legacy comparison) |
| 2026-03-27 | PASS | Re-validated (Phases 1,2,4,5). Exact row parity (753M), 201 dates, 0 gaps, 5 NULL from/to/amount (ABI collision), 0 dupes. Watermark current. |
| 2026-03-27 | PASS | Re-validated after classification refactor + full refresh all 26 chains |
| 2026-03-25 | PASS | Initial validation |

**Date:** 2026-04-05
**Status:** WARN
**Context:** Post-detection grain refactor (PR #3601) revalidation + 6-day backfill

## Coverage
- Date range: 2025-09-08 to 2026-04-05 (210 days)
- Total rows: 897.0M transfers / 896.8M upstream token_transfer events (+169K historical)
- Extraction filter rate: 100%
- Date gaps: None

## Extraction Quality
- Transfer categories: transfer 99.98%, mint 0.01%, burn 0.01%
- Event types: erc20_transfer 100%

## Pricing
- Priced: 0.48% (687K priced / 142.5M total)
- Distinct symbols: 27
- Top tokens: USDT0 ($1.09B), USDE ($62.9M), SUSDAI ($57.5M)
- Anomalies: Max USD $40M

## Data Integrity
- NULL critical columns: All clean
- Duplicates: 0
- Orphan rows: 0
- Address validation: Clean

## Metadata
- Recency watermark: 2026-04-04 20:04:49
- Last synced: 2026-04-05 09:16:23

## Notes
WARN due to extremely low pricing coverage at 0.48%. The chain is dominated by unpriced tokens -- the vast majority of transfer activity involves tokens without CoinGecko mappings. The 27 priced symbols account for only a tiny fraction of total volume. Pricing pipeline coverage expansion needed for Plasma. NULL critical columns improved from 5 (Mar 27) to 0.
