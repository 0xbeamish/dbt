# Token Transfers Validation: BSC

**Date:** 2026-04-05
**Status:** WARN
**Context:** Post-detection grain refactor (PR #3601) revalidation + 6-day backfill

## Coverage
- Date range: 2020-08-31 to 2026-04-05 (2,044 days)
- Total rows: 21.922B transfers / 21.894B upstream token_transfer events
- Extraction filter rate: +28.5M rows from historical dim changes
- Date gaps: None

## Extraction Quality
- Transfer categories: transfer 98.15%, mint 1.23%, burn 0.62%
- Event types: erc20_transfer 100%, tether_nonstandard_burn (45), eip223_transfer (7), tether_nonstandard_mint (1)
- Dim rejoin: aligned

## Pricing
- Priced: 49.77% (39.9M priced / 80.2M total)
- Distinct symbols: 2,558
- Top tokens: WBNB ($160B), DDM ($59B -- inflated), BSC-USD ($9.8B)
- Anomalies: DDM inflated USD volume

## Data Integrity
- NULL critical columns: 19 null from/to/src_hash, 1,502 null amount_raw
- Duplicates: 0
- Orphan rows: 0
- Address validation: 48,211 zero-to-zero

## Metadata
- Recency watermark: synced_through_ts = 2026-04-04 20:04:49
- Last synced: last_synced_at = 2026-04-05 09:16:23

## Notes
WARN status due to null amounts. 19 null from/to/src_hash rows originate from EIP-223 extraction failures where the 4-argument Transfer event has malformed data. 1,502 null amount_raw rows are within acceptable tolerance for a 21.9B row dataset. DDM pricing artifact inflates top token USD volume. 48,211 zero-to-zero address pairs reflect BSC's high volume of contract-internal token mechanics.
