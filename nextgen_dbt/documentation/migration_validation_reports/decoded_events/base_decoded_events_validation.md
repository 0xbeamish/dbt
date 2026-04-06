# Decoded Events Validation: Base

**Date:** 2026-04-05
**Status:** PASS
**Context:** Post-detection grain refactor (PR #3601) revalidation + 6-day backfill

## Coverage
- Date range: 2023-06-15 to 2026-04-04 (1,010 days)
- Total rows: 22.3B decoded / 23.3B source (95.6% decode coverage)
- Date gaps: 15 (Jun-Jul 2023, upstream)

## Join Completeness
- Decoded vs dim-matchable diff: All zeros, 04-01 filled (54M rows)
- Missing decoded events (last 3 days): 0
- Orphan rows: 0

## Decode Quality
- Success rate: 98.21% (1.79% failure)
- Top failing events: Swap (5,093,260), Withdrawal (1,420,056), TransferSingle (681,495), Transfer/EIP-223 (268,279)
- Event categories (top 5):
  - other: 61.24%
  - erc20_transfer: 26.95%
  - single_approval: 9.15%
  - generic_swap: 2.65%

## Data Integrity
- NULL critical columns: All clean (152.8M rows checked)
- Duplicates: 0
- Hash chain integrity: 0 mismatches

## Metadata
- Recency watermark: 2026-04-04 20:04:49
- Last synced: 2026-04-05 08:08:22

## Notes
Largest chain by decoded row count (22.3B). 15-day gap in Jun-Jul 2023 is upstream (chain launched 2023-06-15, early testnet period). 04-01 backfill processed 54M rows cleanly. "other" category dominates due to high bot/MEV activity on Base.
