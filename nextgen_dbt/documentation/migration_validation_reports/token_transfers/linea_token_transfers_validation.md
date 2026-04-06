# Token Transfers Validation: Linea

## Revision History
| Date | Status | Notes |
|------|--------|-------|
| 2026-04-05 | PASS | Post-detection grain refactor (PR #3601) revalidation + 6-day backfill |
| 2026-03-29 | PASS | Full re-validation (pipeline + legacy comparison) |
| 2026-03-27 | PASS | Re-validated (Phases 1,2,4,5). Exact row parity (223M), 988 dates, 0 gaps, 0 NULLs, 0 dupes. Watermark current. |
| 2026-03-27 | PASS | Re-validated after classification refactor + full refresh all 26 chains |
| 2026-03-25 | PASS | Initial validation |

**Date:** 2026-04-05
**Status:** PASS
**Context:** Post-detection grain refactor (PR #3601) revalidation + 6-day backfill

## Coverage
- Date range: 2023-07-14 to 2026-04-05 (997 days)
- Total rows: 221.2M transfers / 221.2M upstream token_transfer events (perfect match)
- Extraction filter rate: 100%
- Date gaps: None

## Extraction Quality
- Transfer categories: transfer 96.29%, mint 2.69%, burn 1.01%
- Event types: erc20_transfer 100%

## Pricing
- Priced: 76.41% (77K priced / 101K total)
- Distinct symbols: 55
- Top tokens: BZR ($164M -- inflated single transfer), LINEA ($18.3M), USDC ($7.1M)
- Anomalies: BZR pricing artifact (single large transfer inflates USD total)

## Data Integrity
- NULL critical columns: All clean
- Duplicates: 0
- Orphan rows: 0
- Address validation: Clean

## Metadata
- Recency watermark: 2026-04-04 20:04:49
- Last synced: 2026-04-05 09:16:23

## Notes
Perfect row match between token_transfers and upstream events. BZR top-token ranking is a known pricing artifact from a single inflated transfer and does not reflect actual volume.
