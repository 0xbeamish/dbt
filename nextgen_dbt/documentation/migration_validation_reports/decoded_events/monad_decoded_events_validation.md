# Decoded Events Validation: Monad

**Date:** 2026-04-05
**Status:** PASS
**Context:** Post-detection grain refactor (PR #3601) revalidation + 6-day backfill

## Coverage
- Date range: 2025-07-08 to 2026-04-03 (227 days)
- Total rows: 547M decoded / 910M source (60.1% decode coverage)
- Date gaps: 43 (early testnet Jul-Sep 2025, all upstream)

## Join Completeness
- Decoded vs dim-matchable diff: All zeros; 04-01 filled (3.6M backfilled)
- Missing decoded events (last 3 days): 0
- Orphan rows: 0

## Decode Quality
- Success rate: 97.13% (2.87% failure)
- Top failing events: Withdrawal (294,953), Swap (273,280), RedeemedDelegation (14,731)
- Event categories (top 5):
  - other: 61.32%
  - erc20_transfer: 27.17%
  - single_approval: 5.87%
  - generic_swap: 5.63%
  - all_approval: 0.00%

## Data Integrity
- NULL critical columns: All clean
- Duplicates: 0
- Hash chain integrity: 0 mismatches

## Metadata
- Recency watermark: 2026-04-04 20:04:49
- Last synced: 2026-04-05 08:08:22

## Notes
43 date gaps are all upstream testnet-era gaps from Jul-Sep 2025. Max date is 04-03 because upstream has not yet ingested 04-04+. 60.1% decode coverage reflects limited dim topic coverage for Monad's ecosystem.
