# Token Transfers Validation: Abstract

**Date:** 2026-04-05
**Status:** PASS
**Context:** Post-detection grain refactor (PR #3601) revalidation + 6-day backfill

## Coverage
- Date range: 2024-10-30 to 2026-04-04 (522 days)
- Total rows: 668M transfers / 668M upstream token_transfer events
- Extraction filter rate: 0% filtered (exact match)
- Date gaps: None

## Extraction Quality
- Transfer categories: transfer 99.82%, mint 0.10%, burn 0.08%
- Event types: erc20_transfer 100%
- Dim rejoin: aligned

## Pricing
- Priced: 4.65% (350K priced / 7.5M total)
- Distinct symbols: 52
- Top tokens: WETH ($31.2M), USDC.E ($21.5M), PENGU ($12.5M)
- Anomalies: None. No negatives, max USD $55K

## Data Integrity
- NULL critical columns: All clean
- Duplicates: 0
- Orphan rows: 0
- Address validation: 1 zero-to-zero (expected)

## Metadata
- Recency watermark: synced_through_ts = 2026-04-04 20:04:49
- Last synced: last_synced_at = 2026-04-05 09:16:23

## Notes
Low pricing coverage (4.65%) expected for a newer chain with limited CoinGecko token mappings. All other metrics are clean.
