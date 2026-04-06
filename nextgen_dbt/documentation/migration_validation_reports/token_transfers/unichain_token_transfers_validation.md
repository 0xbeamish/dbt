# Token Transfers Validation: Unichain

## Revision History
| Date | Status | Notes |
|------|--------|-------|
| 2026-04-05 | FAIL | Post-detection grain refactor revalidation -- 188K orphaned rows on 2026-03-24 |
| 2026-03-29 | PASS | Full re-validation (pipeline + legacy comparison) |
| 2026-03-27 | PASS | Re-validated after classification refactor + full refresh all 26 chains |
| 2026-03-25 | PASS | Initial validation |

**Date:** 2026-04-05
**Status:** FAIL
**Context:** Post-detection grain refactor (PR #3601) revalidation + 6-day backfill

## Coverage
- Date range: 2024-11-05 to 2026-04-04 (508 days)
- Total rows: 164.6M transfers / 164.4M upstream token_transfer events (+188K orphaned rows on 2026-03-24)
- Extraction filter rate: ~100% (orphan excess, not deficit)
- Date gaps: 8 (early Nov - Dec 2024)

## Extraction Quality
- Transfer categories: transfer 99.06%, mint 0.65%, burn 0.29%
- Event types: erc20_transfer 100%

## Pricing
- Priced: 96.18% (265K priced / 275K total)
- Distinct symbols: 24
- Top tokens: USDC ($32.9M), USDT0 ($24.2M), WETH ($22.0M)
- Anomalies: No negatives, max USD $6.5M

## Data Integrity
- NULL critical columns: All clean
- Duplicates: 0
- Orphan rows: 188K on 2026-03-24 (in token_transfers but not in decoded_events); 0 in last 3 days
- Address validation: 3 bad_burn

## Metadata
- Recency watermark: 2026-04-04 20:04:49
- Last synced: 2026-04-05 09:16:23

## Notes
FAIL due to 188K orphaned rows on 2026-03-24 -- these rows exist in token_transfers but have no corresponding decoded_events upstream. The orphans need cleanup. Recent data (last 3 days) shows 0 orphans, indicating the issue is isolated to the 03-24 date. Excellent pricing coverage at 96.18%. The 8 early gaps are from the chain's launch period.
