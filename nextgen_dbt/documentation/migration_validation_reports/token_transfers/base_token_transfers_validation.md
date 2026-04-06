# Token Transfers Validation: Base

**Date:** 2026-04-05
**Status:** PASS
**Context:** Post-detection grain refactor (PR #3601) revalidation + 6-day backfill

## Coverage
- Date range: 2023-06-23 to 2026-04-04 (998 days)
- Total rows: 8.097B transfers / 8.084B upstream token_transfer events
- Extraction filter rate: +13.4M rows from historical dim changes
- Date gaps: 19 (Jun-Jul 2023)

## Extraction Quality
- Transfer categories: transfer 98.19%, mint 1.49%, burn 0.31%
- Event types: erc20_transfer 99.98%, eip223_transfer 0.02%
- Dim rejoin: aligned

## Pricing
- Priced: 66.21% (27.3M priced / 41.2M total)
- Distinct symbols: 1,696
- Top tokens: WETH ($1.48T), USDC ($846B), cbBTC ($250B)
- Anomalies: High USD volumes from DEX flow repetition

## Data Integrity
- NULL critical columns: 23 null amount_raw
- Duplicates: 0
- Orphan rows: 0
- Address validation: 1,711 zero-to-zero

## Metadata
- Recency watermark: synced_through_ts = 2026-04-04 20:04:49
- Last synced: last_synced_at = 2026-04-05 09:16:23

## Notes
High USD volumes (WETH $1.48T, USDC $846B) are driven by DEX flow repetition where the same tokens pass through multiple hops in a single swap route. Jun-Jul 2023 date gaps are from Base's testnet-to-mainnet transition. 23 null amount_raw rows are within acceptable tolerance for 8B+ row dataset.
