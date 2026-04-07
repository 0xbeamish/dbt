# Decoded Events Validation: Plume

**Date:** 2026-04-06
**Status:** FAIL
**Context:** Full-history dedup audit (#3623)

## Coverage
- Date range: 2025-02-20 to 2026-04-05 (400 days)
- Total rows: 145M decoded / 212M source (68.2% decode coverage)
- Date gaps: 10 (early 2025, upstream)

## Join Completeness
- Decoded vs dim-matchable diff: All zeros
- Missing decoded events (last 3 days): 0
- Orphan rows: 0

## Decode Quality
- Success rate: 93.20%
- Top failing events: Swap, CommitReportAccepted, Withdrawn

## Data Integrity
- NULL critical columns: All clean
- **Duplicates: 3 pairs (3 excess rows) across 2 dates (2025-06-07 to 2026-02-02)**
- Hash chain integrity: Verified

## Pipeline Health
- Recency watermark: 2026-04-04
- Health: OK (1 day stale)

## Triage

| Field | Value |
|-------|-------|
| **Severity** | LOW |
| **Root Cause** | Self-reinforcing dupe fan-out, minimal (3 pairs across 2 dates) |
| **Impact** | Negligible — 3 excess rows on 145M. Included in batch dedup for consistency |
| **Fix Type** | Operational (Snowflake dedup) |
| **Fix Command** | CTAS dedup → DELETE → INSERT on NEXTGEN_EVM_2XL |
| **Downstream Impact** | Minimal; re-validate token_transfers after dedup |
| **Verification** | Re-run Phase 4.2 full-history dupe check, expect 0 |

## Notes
Previous audit (2026-04-05) reported 0 dupes using limited-window check. Full-history scan found 3 pairs across 2 dates. 10 date gaps in early 2025 are all upstream.
