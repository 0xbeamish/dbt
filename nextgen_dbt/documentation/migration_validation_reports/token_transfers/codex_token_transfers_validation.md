# Token Transfers Validation: Codex

**Date:** 2026-04-05
**Status:** PASS
**Context:** Post-detection grain refactor (PR #3601) revalidation + 6-day backfill

## Coverage
- Date range: 2024-12-07 to 2026-04-03 (233 days)
- Total rows: 5,839 transfers / 5,839 upstream token_transfer events
- Extraction filter rate: 0% filtered (exact match)
- Date gaps: 20+ (sparse chain, expected)

## Extraction Quality
- Transfer categories: transfer 75%, mint 25% (12 rows in 3-day sample)
- Event types: erc20_transfer 100%
- Dim rejoin: aligned

## Pricing
- Priced: 83.33% (10 priced / 12 total)
- Distinct symbols: 1
- Top tokens: TRYB ($28.5M)
- Anomalies: None

## Data Integrity
- NULL critical columns: All clean
- Duplicates: 0
- Orphan rows: 0
- Address validation: Clean

## Metadata
- Recency watermark: synced_through_ts = 2026-04-04 20:04:49
- Last synced: last_synced_at = 2026-04-05 09:16:23

## Notes
Very low-volume chain with only 5,839 total upstream events and 12 token transfer rows. Date gaps are expected given the sparse activity. Single token (TRYB) dominates all pricing. Category percentages based on small sample size.
