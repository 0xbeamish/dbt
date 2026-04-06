# Decoded Events Validation: Berachain

**Date:** 2026-04-05
**Status:** WARN
**Context:** Post-detection grain refactor (PR #3601) revalidation + 6-day backfill

## Coverage
- Date range: 2025-01-20 to 2026-04-04 (420 days)
- Total rows: 2.40B decoded / 2.94B source (81.4% decode coverage)
- Date gaps: 20 (2026-02-19 to 2026-03-10, upstream)

## Join Completeness
- Decoded vs dim-matchable diff: All zeros, 04-01 filled
- Missing decoded events (last 3 days): 0
- Orphan rows: 0

## Decode Quality
- Success rate: 95.64% (4.36% failure)
- Top failing events: Swap (669,357), Withdrawn (8,764), CommitReportAccepted (2,682), ApprovalForAll (479)
- Event categories (top 5):
  - erc20_transfer: 41.09%
  - other: 30.09%
  - single_approval: 22.86%
  - generic_swap: 5.96%

## Data Integrity
- NULL critical columns: All clean (6.4M rows checked)
- Duplicates: 0
- Hash chain integrity: 0 mismatches

## Metadata
- Recency watermark: 2026-04-04 20:04:49
- Last synced: 2026-04-05 08:08:22

## Notes
WARN due to 20-day upstream gap (2026-02-19 to 2026-03-10). This is a provider-side data gap, not a pipeline issue. 2026-03-31 had 58.4M events (14x normal daily volume) -- likely a burst of activity or airdrop event. High single_approval share (22.86%) is notable compared to other chains.
