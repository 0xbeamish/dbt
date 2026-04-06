# Decoded Events Validation: Story

**Date:** 2026-04-05
**Status:** FAIL
**Context:** Post-detection grain refactor (PR #3601) revalidation + 6-day backfill

## Coverage
- Date range: 2025-01-28 to 2026-03-12 (292 days)
- Total rows: 9,256 decoded / 133M source (0.007% decode coverage)
- Date gaps: 20+ (scattered throughout coverage range)

## Join Completeness
- Decoded vs dim-matchable diff: N/A — no data in last 7 days
- Missing decoded events (last 3 days): 0 (no recent data to compare)
- Orphan rows: 0

## Decode Quality
- Success rate: N/A
- Top failing events: N/A
- Event categories (top 5):
  - other: 100%

## Data Integrity
- NULL critical columns: All clean
- Duplicates: 0
- Hash chain integrity: 0 mismatches

## Metadata
- Recency watermark: NO ENTRY in METADATA_RECENCY
- Last synced: N/A

## Notes
CRITICALLY low coverage — only 9,256 decoded rows out of 133M source events (0.007%). Two compounding issues:

1. **Upstream ingestion halted**: fact_events has been stale since 2026-03-13, with no new data flowing in.
2. **Near-zero dim matchability**: The events metadata dimension has almost no topic_zero coverage for Story-native event signatures, resulting in virtually no events matching for decode.

No recency watermark exists in METADATA_RECENCY, indicating the pipeline has never successfully registered a sync checkpoint for this chain. Requires both upstream ingestion fix and dim coverage expansion before revalidation.
