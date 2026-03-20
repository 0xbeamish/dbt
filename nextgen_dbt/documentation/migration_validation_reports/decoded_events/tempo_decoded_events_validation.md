# Decoded Events Validation: Tempo

**Date:** 2026-03-18
**Status:** PASS
**Schema version:** v2 (no classification columns — decoupled to views)

## Coverage
- Date range: 2026-01-16 to 2026-03-18 (61 days)
- Total rows: 1,470,540 decoded / 1,500,893 source (98.0% decode coverage)
- Date gaps: 1 date (2026-01-18) — confirmed missing in source too

## Join Completeness
- Decoded vs dim-matchable diff: **0 on all 8 dates checked**
- Missing decoded events: **0**
- Orphan rows: **0**

## Decode Quality
- Success rate: **~100%** (4 failures out of 1,300,720 in 3-day window)
- Override path exercised: Yes (Tempo has `additional_chain_metadata:decoded_event_data` for TIP-20 events)

## Data Integrity
- NULL critical columns: **All clean** (0 NULLs across 8 columns)
- Duplicates: **0**
- Hash chain integrity: **Verified** (0 mismatches)

## Metadata
- Recency watermark: 2026-03-18 05:15:15.832
- Last synced: 2026-03-18 13:08:34.882

## Notes
- First chain validated on v2 schema (classifications decoupled from base table)
- 98% decode coverage (vs 88% for unichain, 65% for ink) — Tempo has high dim match rate
- Override code path confirmed working (TIP-20 decoded events via `additional_chain_metadata`)
