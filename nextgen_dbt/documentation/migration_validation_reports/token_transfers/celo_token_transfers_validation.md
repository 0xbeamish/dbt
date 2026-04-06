# Token Transfers Validation: Celo

**Date:** 2026-04-05
**Status:** PASS
**Context:** Post-detection grain refactor (PR #3601) revalidation + 6-day backfill

## Coverage
- Date range: 2020-04-22 to 2026-04-04 (2,164 days)
- Total rows: 3.499B transfers / 3.491B upstream token_transfer events
- Extraction filter rate: +7.7M rows from historical dim changes
- Date gaps: 10 (Apr-May 2020)

## Extraction Quality
- Transfer categories: transfer 98.69%, mint 0.76%, burn 0.55%
- Event types: erc20_transfer 100%, eip223_transfer (49)
- Dim rejoin: aligned

## Pricing
- Priced: 98.67% (16.7M priced / 16.9M total)
- Distinct symbols: 42
- Top tokens: USDT ($33.8M), BRLA ($17.9M), CELO ($5.7M)
- Anomalies: None. Max USD $3.03M

## Data Integrity
- NULL critical columns: All clean
- Duplicates: 0
- Orphan rows: 0
- Address validation: Clean

## Metadata
- Recency watermark: synced_through_ts = 2026-04-04 20:04:49
- Last synced: last_synced_at = 2026-04-05 09:16:23

## Notes
Excellent pricing coverage at 98.67%, reflecting Celo's focused token ecosystem with well-mapped CoinGecko entries. Early 2020 date gaps are from Celo's initial mainnet launch. Only 49 EIP-223 transfer events across the entire history.
