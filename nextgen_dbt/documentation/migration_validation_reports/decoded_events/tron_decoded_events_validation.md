# Decoded Events Validation: Tron

**Date:** 2026-04-05
**Status:** PASS
**Context:** Post-detection grain refactor (PR #3601) revalidation + 6-day backfill

## Coverage
- Date range: 2018-10-11 to 2026-04-05 (2,728 days)
- Total rows: 3.725B decoded / 4.887B source (76.2% decode coverage)
- Date gaps: 6 (2026-03-10 through 2026-03-15 — known upstream gap, documented in MEMORY.md)

## Join Completeness
- Decoded vs dim-matchable diff: All zeros across daily diff; 04-01 filled
- Missing decoded events (last 3 days): 0
- Orphan rows: 0

## Decode Quality
- Success rate: 100.00% (zero failures — all rows use pre-decoded override path)
- Top failing events: N/A
- Event categories (top 5):
  - erc20_transfer: 100%

## Data Integrity
- NULL critical columns: All clean (7.41M NULL-safe checked)
- Duplicates: 0
- Hash chain integrity: 0 mismatches

## Metadata
- Recency watermark: synced_through_ts = 2026-04-04 20:04:49
- Last synced: 2026-04-05 08:08:22

## Notes
100% decode success rate because all Tron events use the pre-decoded override path via `additional_chain_metadata:decoded_event_data`. The decode UDF is never called. 100% of decoded events classify as erc20_transfer because the events metadata dimension only has Transfer (erc20_transfer) classified for Tron. Dim coverage expansion needed for Tron-specific event signatures. The 6-day upstream gap (Mar 10-15) is a known issue previously documented.
