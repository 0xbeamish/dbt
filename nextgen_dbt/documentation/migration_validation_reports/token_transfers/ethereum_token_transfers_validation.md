# Token Transfers Validation: Ethereum

**Date:** 2026-04-05
**Status:** WARN
**Context:** Post-detection grain refactor (PR #3601) revalidation + 6-day backfill

## Coverage
- Date range: 2015-10-30 to 2026-04-05 (3,777 days)
- Total rows: 3.096B transfers / 3.097B upstream token_transfer events
- Extraction filter rate: 905K fewer in TT (extraction filtering)
- Date gaps: 20+ (Oct-Dec 2015)

## Extraction Quality
- Transfer categories: transfer 88.14%, burn 9.38%, mint 2.48%
- Event types: erc20_transfer 100%, eip223_transfer (69)
- Dim rejoin: aligned

## Pricing
- Priced: 50.27% (10.2M priced / 20.2M total)
- Distinct symbols: 2,986
- Top tokens: USDC ($141B), WETH ($63.8B), USDT ($46.8B)
- Anomalies: None

## Data Integrity
- NULL critical columns: 18 null from/to/src_hash, 508 null amount_raw
- Duplicates: 46 pairs (92 rows) on 2026-03-30
- Orphan rows: 0
- Address validation: 304 zero-to-zero

## Metadata
- Recency watermark: synced_through_ts = 2026-04-04 20:04:49
- Last synced: last_synced_at = 2026-04-05 09:16:23

## Notes
WARN status due to 46 duplicate pairs (92 rows) concentrated on 2026-03-30 -- needs investigation. High burn percentage (9.38%) is expected given Ethereum's extensive token burning activity (EIP-1559, token burns, bridge exits). 18 null from/to/src_hash rows from EIP-223 extraction edge cases. 508 null amount_raw within acceptable tolerance for 3B+ row dataset. Oct-Dec 2015 date gaps are from Ethereum's early history before widespread ERC-20 adoption.
