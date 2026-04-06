# Decoded Events Validation: BSC

**Date:** 2026-04-05
**Status:** WARN
**Context:** Post-detection grain refactor (PR #3601) revalidation + 6-day backfill

## Coverage
- Date range: 2020-08-29 to 2026-04-05 (2,046 days)
- Total rows: 44.0B decoded / 46.5B source (94.7% decode coverage)
- Date gaps: None

## Join Completeness
- Decoded vs dim-matchable diff: Near-zero (+2 on 03-31), 04-01 filled (55.9M rows)
- Missing decoded events (last 3 days): 0
- Orphan rows: 0

## Decode Quality
- Success rate: 97.65% (2.35% failure)
- Top failing events: Withdrawal (4,452,590), Swap (3,998,027), TransferSingle (343,097), RewardAdded (57,042)
- Event categories (top 5):
  - erc20_transfer: 54.38%
  - other: 19.53%
  - single_approval: 13.74%
  - generic_swap: 12.35%

## Data Integrity
- NULL critical columns: All clean (147.6M rows checked)
- Duplicates: 2 pairs
- Hash chain integrity: 0 mismatches

## Metadata
- Recency watermark: 2026-04-04 20:04:49
- Last synced: 2026-04-05 08:08:22

## Notes
WARN due to 2 duplicate pairs. Second-largest chain by volume (44.0B decoded rows). No date gaps across the full 2,046-day range. Withdrawal is the top failure event (ahead of Swap), which is unusual -- driven by high WBNB unwrap volume on BSC. +2 diff on 03-31 is negligible.
