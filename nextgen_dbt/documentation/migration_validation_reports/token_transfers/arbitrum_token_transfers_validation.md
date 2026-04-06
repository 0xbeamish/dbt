# Token Transfers Validation: Arbitrum

**Date:** 2026-04-05
**Status:** PASS
**Context:** Post-detection grain refactor (PR #3601) revalidation + 6-day backfill

## Coverage
- Date range: 2021-05-30 to 2026-04-04 (1,754 days)
- Total rows: 2.876B transfers / 2.873B upstream token_transfer events
- Extraction filter rate: +2.3M rows in TT from historical dim changes
- Date gaps: 17 (early 2021)

## Extraction Quality
- Transfer categories: transfer 93.62%, mint 3.96%, burn 2.42%
- Event types: erc20_transfer 99.52%, eip223_transfer 0.48%
- Dim rejoin: aligned

## Pricing
- Priced: 79.77% (4.4M priced / 5.5M total)
- Distinct symbols: 415
- Top tokens: USDC ($4.8B), BZR ($2.75B -- inflated), USDT0 ($738.7M)
- Anomalies: BZR inflated USD volume. No negatives

## Data Integrity
- NULL critical columns: 1 null amount_raw
- Duplicates: 0
- Orphan rows: 0
- Address validation: 111 zero-to-zero

## Metadata
- Recency watermark: synced_through_ts = 2026-04-04 20:04:49
- Last synced: last_synced_at = 2026-04-05 09:16:23

## Notes
BZR pricing artifact inflates top token USD volume. Early 2021 date gaps are expected from Arbitrum's initial launch period. EIP-223 transfers account for 0.48% of event types.
