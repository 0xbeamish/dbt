# Decoded Events Validation: Arbitrum

**Date:** 2026-04-05
**Status:** PASS
**Context:** Post-detection grain refactor (PR #3601) revalidation + 6-day backfill

## Coverage
- Date range: 2021-05-29 to 2026-04-04 (1,772 days)
- Total rows: 6.67B decoded / 7.07B source (94.3% decode coverage)
- Date gaps: None

## Join Completeness
- Decoded vs dim-matchable diff: All zeros, 04-01 filled
- Missing decoded events (last 3 days): 0
- Orphan rows: 0

## Decode Quality
- Success rate: 91.87% (8.13% failure)
- Top failing events: Swap (1,170,019), EventLog1 (803,017), EventLog2 (225,296), ParameterUpdated (61,866), TransferSingle (56,444)
- Event categories (top 5):
  - erc20_transfer: 53.70%
  - other: 30.15%
  - generic_swap: 9.29%
  - single_approval: 6.60%

## Data Integrity
- NULL critical columns: All clean (10.3M rows checked)
- Duplicates: 0
- Hash chain integrity: 0 mismatches

## Metadata
- Recency watermark: 2026-04-04 20:04:49
- Last synced: 2026-04-05 08:08:22

## Notes
Higher failure rate (8.13%) driven primarily by Swap and Stylus EventLog1/EventLog2 events that lack standard ABI signatures. No data gaps across the full 1,772-day range.
