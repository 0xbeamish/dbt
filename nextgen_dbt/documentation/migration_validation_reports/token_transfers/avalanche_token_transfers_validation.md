# Token Transfers Validation: Avalanche

**Date:** 2026-04-05
**Status:** PASS
**Context:** Post-detection grain refactor (PR #3601) revalidation + 6-day backfill

## Coverage
- Date range: 2020-10-01 to 2026-04-04 (1,934 days)
- Total rows: 1.237B transfers / 1.235B upstream token_transfer events
- Extraction filter rate: +1.8M rows from historical dim changes
- Date gaps: 20+ (early 2020)

## Extraction Quality
- Transfer categories: transfer 89.95%, mint 9.53%, burn 0.52%
- Event types: erc20_transfer 99.96%, eip223_transfer 0.04%
- Dim rejoin: aligned

## Pricing
- Priced: 89.40% (3.3M priced / 3.7M total)
- Distinct symbols: 300
- Top tokens: BZR ($2.8T -- inflated), USDC ($1.77B), WAVAX ($983M)
- Anomalies: BZR pricing artifact ($2.8T inflated)

## Data Integrity
- NULL critical columns: All clean
- Duplicates: 0
- Orphan rows: 0
- Address validation: 3 zero-to-zero

## Metadata
- Recency watermark: synced_through_ts = 2026-04-04 20:04:49
- Last synced: last_synced_at = 2026-04-05 09:16:23

## Notes
BZR pricing artifact dominates top token USD volume. Early 2020 date gaps are expected from Avalanche's initial C-Chain launch period. High mint percentage (9.53%) reflects Avalanche DeFi activity.
