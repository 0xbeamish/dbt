# Token Transfers Validation: Monad

## Revision History
| Date | Status | Notes |
|------|--------|-------|
| 2026-04-05 | PASS | Post-detection grain refactor (PR #3601) revalidation + 6-day backfill |
| 2026-03-29 | PASS | Full re-validation (pipeline + legacy comparison) |
| 2026-03-27 | FAIL | Re-validated (Phases 1,2,4,5). 86 date gaps persist. 3,096 NULL from/to, 3,112 NULL amount_raw (ABI collision artifacts). Watermark current. |
| 2026-03-27 | PASS | Re-validated after classification refactor + full refresh all 26 chains |
| 2026-03-25 | FAIL | Date gaps, NULL amount_raw, broken enriched view |

**Date:** 2026-04-05
**Status:** PASS
**Context:** Post-detection grain refactor (PR #3601) revalidation + 6-day backfill

## Coverage
- Date range: 2025-07-08 to 2026-04-03 (184 days)
- Total rows: 141.1M transfers / 139.9M upstream token_transfer events (+1.1M historical)
- Extraction filter rate: 100%
- Date gaps: 86 (early testnet Jul-Sep 2025)

## Extraction Quality
- Transfer categories: transfer 98.21%, mint 1.50%, burn 0.29%
- Event types: erc20_transfer 100%

## Pricing
- Priced: 93.87% (2.0M priced / 2.2M total)
- Distinct symbols: 38
- Top tokens: USDC ($10.9B), AUSD ($129M), WETH ($79M)
- Anomalies: No negatives, max USD $6.0M

## Data Integrity
- NULL critical columns: 1 null amount_raw
- Duplicates: 0
- Orphan rows: 0
- Address validation: 1 bad_burn (zero-to-zero)

## Metadata
- Recency watermark: 2026-04-04 20:04:49
- Last synced: 2026-04-05 09:16:23

## Notes
86 date gaps are from the early testnet period (Jul-Sep 2025) when the chain had intermittent activity. 1 null amount_raw and 1 zero-to-zero bad_burn are negligible. NULL count improved significantly from 3,112 (Mar 27) to 1, indicating prior ABI collision artifacts were cleaned up.
