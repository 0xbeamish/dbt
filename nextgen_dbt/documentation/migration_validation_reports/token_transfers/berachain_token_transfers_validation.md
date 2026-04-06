# Token Transfers Validation: Berachain

**Date:** 2026-04-05
**Status:** PASS
**Context:** Post-detection grain refactor (PR #3601) revalidation + 6-day backfill

## Coverage
- Date range: 2025-01-20 to 2026-04-04 (420 days)
- Total rows: 1.456B transfers / 1.455B upstream token_transfer events
- Extraction filter rate: +1M rows from historical dim changes
- Date gaps: 20-day gap 2026-02-19 to 2026-03-10 (upstream)

## Extraction Quality
- Transfer categories: transfer 88.92%, mint 10.41%, burn 0.67%
- Event types: erc20_transfer 100%
- Dim rejoin: aligned

## Pricing
- Priced: 76.57% (2.0M priced / 2.6M total)
- Distinct symbols: 58
- Top tokens: USDC.E ($11.5M), USDT0 ($7.6M), WETH ($4.4M)
- Anomalies: None. No negatives, max USD $618K

## Data Integrity
- NULL critical columns: All clean
- Duplicates: 0
- Orphan rows: 0
- Address validation: 13 zero-to-zero

## Metadata
- Recency watermark: synced_through_ts = 2026-04-04 20:04:49
- Last synced: last_synced_at = 2026-04-05 09:16:23

## Notes
20-day gap (2026-02-19 to 2026-03-10) is an upstream data issue, not a token transfers pipeline problem. High mint percentage (10.41%) reflects Berachain's DeFi-native design with active liquidity provisioning.
