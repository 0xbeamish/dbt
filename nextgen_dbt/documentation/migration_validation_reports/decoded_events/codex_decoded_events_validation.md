# Decoded Events Validation: Codex

**Date:** 2026-03-18
**Status:** PASS
**Schema version:** v2 (no classification columns)

## Coverage
- Date range: 2024-10-14 to 2026-03-17 (298 decoded / 300 source days)
- Total rows: 49,252 decoded / 50,944 source (96.7% decode coverage)
- Date gaps: 2 dates (2024-12-09, 2025-10-19) — 1-2 events each with no dim match, not a pipeline issue

## Join Completeness
- Decoded vs dim-matchable diff: **0 on all 3 dates checked**
- Missing decoded events: 0
- Orphan rows: 0

## Decode Quality
- Success rate: **100%** (0 failures)

## Data Integrity
- NULL critical columns: **All clean**
- Duplicates: **0**
- Hash chain integrity: **Verified**

## Metadata
- Recency watermark: 2026-03-18 05:15:15.832
- Last synced: 2026-03-18 15:02:29.457
