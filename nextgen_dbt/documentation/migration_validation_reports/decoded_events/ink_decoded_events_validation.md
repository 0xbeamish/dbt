# Decoded Events Validation: Ink

**Date:** 2026-04-06
**Status:** FAIL
**Context:** Full-history dedup audit (#3623)

## Coverage
- Date range: 2024-12-07 to 2026-04-04 (484 days)
- Total rows: 170M decoded / 268M source (63.5% decode coverage)
- Date gaps: None

## Join Completeness
- Decoded vs dim-matchable diff: All zeros
- Missing decoded events (last 3 days): 0
- Orphan rows: 0

## Decode Quality
- Success rate: 96.55%
- Top failing events: Swap, Withdrawal, NftSettingsSet

## Data Integrity
- NULL critical columns: All clean
- **Duplicates: 296 pairs (296 excess rows) across 86 dates (2025-11-08 to 2026-03-30)**
- Hash chain integrity: Verified

## Pipeline Health
- Recency watermark: 2026-04-04
- Health: OK (2 days stale)

## Triage

| Field | Value |
|-------|-------|
| **Severity** | HIGH |
| **Root Cause** | Self-reinforcing dupe fan-out via existing_decoded LEFT JOIN. Previous audit found only 3 pairs in recent window; full-history scan found 296 |
| **Impact** | 296 excess rows across 86 dates. Cascades to token_transfers if dupe rows match transfer events |
| **Fix Type** | Operational (Snowflake dedup) |
| **Fix Command** | CTAS dedup → DELETE → INSERT on NEXTGEN_EVM_2XL |
| **Downstream Impact** | Re-validate token_transfers after dedup |
| **Verification** | Re-run Phase 4.2 full-history dupe check, expect 0 |

## Notes
Previous audit (2026-04-05) found only 3 dupe pairs in a limited window, classified as boundary artifacts. Full-history scan revealed 296 pairs spanning 86 dates — ongoing self-reinforcing dupes, not one-time artifacts.
