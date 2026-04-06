# Token Transfers Validation: Sonic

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
- Date range: 2024-12-05 to 2026-04-05 (484 days)
- Total rows: 401.7M transfers / 401.7M upstream token_transfer events
- Extraction filter rate: 100% (perfect match)
- Date gaps: 3 (2026-03-26 to 2026-03-28, upstream -- fact_events also empty)

## Extraction Quality
- Transfer categories: transfer 92.47%, mint 4.21%, burn 3.33%
- Event types: erc20_transfer 99.9998%, tether_nonstandard_burn (1 row)

## Pricing
- Priced: 72.44% (272K priced / 376K total)
- Distinct symbols: 80
- Top tokens: USDC ($122.9M), WS ($10.2M), WETH ($6.7M)
- Anomalies: No negatives, max USD $3.8M

## Data Integrity
- NULL critical columns: All clean
- Duplicates: 0
- Orphan rows: 0
- Address validation: Clean

## Metadata
- Recency watermark: 2026-04-04 20:04:49
- Last synced: 2026-04-05 09:16:23

## Notes
Perfect row match. The 3-day gap (2026-03-26 to 2026-03-28) is an upstream issue -- fact_events is also empty for those dates. Single tether_nonstandard_burn row is expected edge case. 80 distinct priced symbols indicates a healthy DeFi ecosystem.
