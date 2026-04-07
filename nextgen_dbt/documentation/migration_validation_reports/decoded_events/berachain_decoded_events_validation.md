# Decoded Events Validation: Berachain

**Date:** 2026-04-06
**Status:** FAIL
**Context:** Full-history dedup audit (#3623)

## Coverage
- Date range: 2025-01-20 to 2026-04-04 (420 days)
- Total rows: 2.40B decoded / 3.04B source (78.8% decode coverage)
- Date gaps: 20 (2026-02-19 to 2026-03-10, upstream)

## Join Completeness
- Decoded vs dim-matchable diff: All zeros
- Missing decoded events (last 3 days): 0
- Orphan rows: 0

## Decode Quality
- Success rate: 96.61%
- Top failing events: Swap, Withdrawn, CommitReportAccepted, ApprovalForAll

## Data Integrity
- NULL critical columns: All clean
- **Duplicates: 3,026 pairs (3,026 excess rows) across 235 dates (2025-07-10 to 2026-03-23)**
- Hash chain integrity: Verified

## Pipeline Health
- Recency watermark: 2026-04-04
- Health: OK (2 days stale)

## Triage

| Field | Value |
|-------|-------|
| **Severity** | HIGH |
| **Root Cause** | Self-reinforcing dupe fan-out via existing_decoded LEFT JOIN. Full-history scan revealed dupes missed by prior 3-day window checks |
| **Impact** | 3,026 excess rows across 235 dates. Cascades to token_transfers if dupe rows match transfer events |
| **Fix Type** | Operational (Snowflake dedup) |
| **Fix Command** | CTAS dedup → DELETE → INSERT on NEXTGEN_EVM_2XL (see dedup procedure in validation skill) |
| **Downstream Impact** | Re-validate token_transfers after dedup |
| **Verification** | Re-run Phase 4.2 full-history dupe check, expect 0 |

## Notes
Previous audit (2026-04-05) reported 0 dupes using a limited-window check. Full-history scan on 2XL warehouse revealed 3,026 dupe pairs spanning 235 dates. 20-day upstream gap (2026-02-19 to 2026-03-10) is a provider-side data gap, not a pipeline issue.
