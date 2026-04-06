# Token Transfers Validation: Ink

## Revision History
| Date | Status | Notes |
|------|--------|-------|
| 2026-04-05 | FAIL | Spurious rows: 100.6M non-token-transfer events in historical data |
| 2026-03-29 | PASS | Full re-validation (pipeline + legacy comparison) |

**Date:** 2026-04-05
**Status:** FAIL
**Context:** Post-detection grain refactor (PR #3601) revalidation + 6-day backfill

## Coverage
- Date range: 2024-12-07 to 2026-04-04 (484 days)
- Total rows: 149.6M transfers / 48.8M upstream token_transfer events
- Extraction filter rate: 33% actual Transfer events -- 100.6M spurious rows with non-token-transfer topic_0
- Date gaps: None

## Extraction Quality
- Transfer categories (recent 3d): transfer 95.16%, mint 3.44%, burn 1.41%
- Event types: erc20_transfer 100%
- Spurious event breakdown: Approval 12.3M, Swap 8.2M, and others

## Pricing
- Priced: 87.07% (178K priced / 204K total)
- Distinct symbols: 21
- Top tokens: USDT0 ($585M), WETH ($414M), KBTC ($156M)
- Anomalies: None

## Data Integrity
- NULL critical columns: All clean
- Duplicates: 0
- Orphan rows: 0
- Address validation: 2 bad_burn (zero-to-zero)

## Metadata
- Recency watermark: 2026-04-04 20:04:49
- Last synced: 2026-04-05 09:16:23

## Notes
Historical backfill loaded all events instead of just token_transfers, resulting in 100.6M spurious rows (Approval, Swap, etc.). Only 33% of total rows are actual Transfer events. Recent 7 days of data are clean and correctly filtered. A targeted historical cleanup is needed to remove non-token-transfer rows.
