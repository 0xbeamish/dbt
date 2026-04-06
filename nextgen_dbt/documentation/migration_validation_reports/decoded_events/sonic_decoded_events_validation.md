# Decoded Events Validation: Sonic

**Date:** 2026-04-05
**Status:** PASS
**Context:** Post-detection grain refactor (PR #3601) revalidation + 6-day backfill

## Coverage
- Date range: 2024-12-01 to 2026-04-05 (488 days)
- Total rows: 1.015B decoded / 1.235B source (82.2% decode coverage)
- Date gaps: 3 (2026-03-26, 2026-03-27, 2026-03-28 — confirmed upstream; fact_events also has zero rows for these dates)

## Join Completeness
- Decoded vs dim-matchable diff: All zeros across daily diff; 04-01 filled
- Missing decoded events (last 3 days): 0
- Orphan rows: 0

## Decode Quality
- Success rate: 95.28% (4.72% failure)
- Top failing events: Swap (151K), CommitReportAccepted (7.4K), Withdrawal (4.6K)
- Event categories (top 5):
  - other: 60.5%
  - erc20_transfer: 28.1%
  - generic_swap: 8.4%
  - single_approval: 2.9%
  - tether_nonstandard_burn: <0.01%

## Data Integrity
- NULL critical columns: All clean (1.34M NULL-safe checked)
- Duplicates: 0
- Hash chain integrity: 0 mismatches

## Metadata
- Recency watermark: synced_through_ts = 2026-04-04 20:04:49
- Last synced: 2026-04-05 08:08:22

## Notes
3-day gap (Mar 26-28) is an upstream issue — fact_events also has zero rows for those dates, confirming this is not a decoded events pipeline problem. No action required on the decoded events side.
