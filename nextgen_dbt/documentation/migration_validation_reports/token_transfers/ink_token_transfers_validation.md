# Token Transfers Validation: Ink

## Revision History
| Date | Status | Notes |
|------|--------|-------|
| 2026-03-29 | PASS | Full re-validation (pipeline + legacy comparison) |

**Date:** 2026-03-29
**Status:** PASS

## Coverage
- Date range: 2024-12-07 to 2026-03-26 (475 days)
- Total rows: 164,867,459
- Date gaps: None

## Extraction Quality (3-day window: 177,563 rows)
- Transfer categories: transfer 97.57%, mint 1.72%, burn 0.71%
- NULL from_address: 0, NULL to_address: 0, NULL amount_raw: 0

## Pricing (from VW_TOKEN_TRANSFERS_ENRICHED)
- Priced: 92.71% (164,626 / 177,563)
- Distinct symbols: 23

## Data Integrity
- NULL critical columns: All clean (0 NULLs across all critical columns)
- Duplicates: 0
- Orphan rows: 0

## Metadata
- Recency watermark: 2026-03-26 14:15:17
- Last synced: 2026-03-27 10:22:59

## Legacy Comparison
- Token transfers core: **PASS** (amount_raw, contract_address, from_address, to_address, block_timestamp)
- Stablecoin tests: N/A (no legacy stablecoin table)

## Notes
- ISSUE: Historical data (2024-12-07 to 2026-03-21) contains ~100M non-transfer events (Swap, Approval, etc.). Recent data (post 3/21) is clean. Backfill cleanup needed.
