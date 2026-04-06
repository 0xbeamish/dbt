# Token Transfers Validation: Sei

## Revision History
| Date | Status | Notes |
|------|--------|-------|
| 2026-04-05 | PASS | Post-detection grain refactor (PR #3601) revalidation + 6-day backfill |
| 2026-03-29 | PASS | Full re-validation (pipeline + legacy comparison) |
| 2026-03-27 | PASS | Re-validated (Phases 1,2,4,5). Exact row parity (281M), 670 dates, 0 gaps, 1,406 NULL from/to (ABI collision, 0.38%), 0 dupes. Watermark current. |
| 2026-03-27 | PASS | Initial validation after classification refactor + full refresh |

**Date:** 2026-04-05
**Status:** PASS
**Context:** Post-detection grain refactor (PR #3601) revalidation + 6-day backfill

## Coverage
- Date range: 2024-05-27 to 2026-04-05 (679 days)
- Total rows: 282.3M transfers / 282.3M upstream token_transfer events
- Extraction filter rate: 100% (perfect match)
- Date gaps: None

## Extraction Quality
- Transfer categories: transfer 99.55%, mint 0.28%, burn 0.17%
- Event types: erc20_transfer 100%

## Pricing
- Priced: 81.80% (308K priced / 377K total)
- Distinct symbols: 25
- Top tokens: USDC ($206.4M), WSEI ($116.3M), WBTC ($60.4M)
- Anomalies: No negatives, max USD $6.84M

## Data Integrity
- NULL critical columns: 4 null amount_raw
- Duplicates: 0
- Orphan rows: 0
- Address validation: Clean

## Metadata
- Recency watermark: 2026-04-04 20:04:49
- Last synced: 2026-04-05 09:16:23

## Notes
Solid extraction with perfect row match. 4 null amount_raw values are minor. High pricing coverage at 81.80%.
