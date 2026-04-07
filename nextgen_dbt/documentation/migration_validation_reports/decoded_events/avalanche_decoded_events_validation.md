# Decoded Events Validation: Avalanche

**Date:** 2026-04-06
**Status:** PASS
**Context:** Full-history dedup audit (#3623)

## Coverage
- Date range: 2020-09-28 to 2026-04-04 (1,951 days)
- Total rows: 2.77B decoded / 2.96B source (93.7% decode coverage)
- Date gaps: 64 (34 upstream from fact_events; 30 early chain days Oct 2020-Jan 2021 with no decodable events)

## Join Completeness
- Decoded vs dim-matchable diff: Near-zero (+1/+4 negligible on 03-29/03-30), 04-01 filled
- Missing decoded events (last 3 days): 0
- Orphan rows: 0

## Decode Quality
- Success rate: 94.97% (5.03% failure)
- Top failing events: Swap (805,147), Withdrawal (74,802), EventLog1 (65,055), EventLog2 (20,669), ReceiveCrossChainMessage (19,303)
- Event categories (top 5):
  - erc20_transfer: 47.63%
  - other: 40.77%
  - generic_swap: 7.57%
  - single_approval: 3.99%

## Data Integrity
- NULL critical columns: All clean
- Duplicates: 100 pairs (100 excess rows) across 28 dates (2021-12-06 to 2026-03-30) — negligible on 2.77B rows (0.0000036%)
- Hash chain integrity: Verified

## Pipeline Health
- Recency watermark: 2026-04-04
- Health: OK (2 days stale)

## Notes
Full-history dupe scan found 100 pairs (up from 5 in limited-window check). Negligible relative to 2.77B rows — included in batch dedup for consistency. 64 date gaps are all upstream or early-chain days with no decodable events.
