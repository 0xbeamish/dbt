# Token Transfers Validation: TEMPO

**Date:** 2026-03-20
**Status:** FAIL (pipeline correct, pricing unresolved)

## Coverage
- Date range: 2026-01-16 to 2026-03-20 (63 days)
- Total rows: 1,937,631 transfers / 1,938,419 upstream token_transfer events
- Extraction filter rate: 0.04% (788 filtered — zero/null amounts)
- Date gaps: 1 (2026-01-18 — matches upstream)

## Extraction Quality
- Transfer categories: transfer 99.90%, mint 0.08%, burn 0.03%
- Event types: 100% erc20_transfer/Transfer
- Transfer classifications: transfer 99.90%, mint 0.08%, burn 0.03%
  - No reserve/bridge classifications (no protocol contracts mapped for tempo yet)
- Dim rejoin: Clean (0 mismatches)
- Unrecognized event types: 0

## Pricing
- Priced: **0.00%** (0 / 1,779,577) — all UNMAPPED
  - Tempo tokens not yet in daily_token_prices_by_chain. Flag for pricing dim expansion.
- Distinct symbols: 1 (UNMAPPED)
- Amount sanity: Clean (min_raw=1, no negatives, no overflow)

## Data Integrity
- NULL critical columns: All clean (1,779,577 rows checked)
- Duplicates: 0
- Orphan rows: 0
- Address validation: 29 zero-to-zero transfers classified as 'mint' (CASE priority, not a bug)

## Metadata
- Recency watermark: 2026-03-19 07:15:49.048
- Last synced: 2026-03-20 13:02:50.547
