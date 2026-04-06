# Token Transfers Validation: Tron

## Revision History
| Date | Status | Notes |
|------|--------|-------|
| 2026-04-05 | FAIL | Post-detection grain refactor revalidation -- 11 days stale, upstream override path yields 0 rows |
| 2026-03-29 | PASS | Full re-validation (pipeline + legacy comparison) |
| 2026-03-27 | PASS | Re-validated with full phase suite (Phases 1/2/4/5). Added full history coverage, watermark tracking |
| 2026-03-27 | PASS | Initial validation after classification refactor + full refresh all 26 chains |

**Date:** 2026-04-05
**Status:** FAIL
**Context:** Post-detection grain refactor (PR #3601) revalidation + 6-day backfill

## Coverage
- Date range: 2018-10-11 to 2026-03-25 (2,717 days)
- Total rows: 3.699B transfers / 0 upstream token_transfer events (has_event_data=FALSE on all tron decoded_events)
- Extraction filter rate: N/A -- upstream shows 0 rows due to override path
- Date gaps: 6 (2026-03-10 to 2026-03-15, known upstream gap)

## Extraction Quality
- Transfer categories: N/A -- no data in last 3 days
- Event types: N/A -- no data in last 3 days

## Pricing
- Priced: N/A
- Distinct symbols: N/A
- Top tokens: N/A
- Anomalies: N/A

## Data Integrity
- NULL critical columns: N/A
- Duplicates: 0
- Orphan rows: 0
- Address validation: N/A

## Metadata
- Recency watermark: 2026-04-04 20:04:49
- Last synced: 2026-04-05 09:16:23

## Notes
FAIL due to staleness. Tron uses the 100% pre-decoded override path (has_event_data=FALSE on all decoded_events rows). Token transfers max_date is 2026-03-25, which is 11 days behind. The pipeline needs a catch-up run. Known 6-day upstream gap from 2026-03-10 to 2026-03-15 in fact_events. The 3.699B rows represent the largest token_transfers table across all chains.
