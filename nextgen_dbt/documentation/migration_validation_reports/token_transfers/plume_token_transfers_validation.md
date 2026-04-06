# Token Transfers Validation: Plume

## Revision History
| Date | Status | Notes |
|------|--------|-------|
| 2026-04-05 | PASS | Post-detection grain refactor (PR #3601) revalidation + 6-day backfill |
| 2026-03-29 | PASS | Full re-validation (pipeline + legacy comparison) |
| 2026-03-27 | PASS | Re-validated after classification refactor + full refresh all 26 chains |
| 2026-03-25 | PASS | Initial validation (with caveats on enriched view) |

**Date:** 2026-04-05
**Status:** PASS
**Context:** Post-detection grain refactor (PR #3601) revalidation + 6-day backfill

## Coverage
- Date range: 2025-03-05 to 2026-04-05 (388 days)
- Total rows: 75.4M transfers / 75.4M upstream token_transfer events (perfect match)
- Extraction filter rate: 100%
- Date gaps: 9 (early Mar 2025)

## Extraction Quality
- Transfer categories: transfer 80.28%, mint 10.93%, burn 8.79%
- Event types: erc20_transfer 100%

## Pricing
- Priced: 82.46% (44.9K priced / 54.5K total)
- Distinct symbols: 27
- Top tokens: PUSD ($18.7M), USDC ($10.6M), NALPHA ($2.3M)
- Anomalies: Max USD $1.2M

## Data Integrity
- NULL critical columns: All clean
- Duplicates: 0
- Orphan rows: 0
- Address validation: Clean

## Metadata
- Recency watermark: 2026-04-04 20:04:49
- Last synced: 2026-04-05 09:16:23

## Notes
High mint/burn rates (10.93% / 8.79%) are expected for an RWA-focused chain where tokenized assets are frequently minted and redeemed. Perfect row match between token_transfers and upstream events. 9 early date gaps are from the chain's launch period.
