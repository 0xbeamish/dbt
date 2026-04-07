# Decoded Events Validation: Monad

**Date:** 2026-04-06
**Status:** FAIL
**Context:** Full-history dedup audit (#3623)

## Coverage
- Date range: 2025-07-08 to 2026-04-03 (227 days)
- Total rows: 547M decoded / 919M source (59.5% decode coverage)
- Date gaps: 43 (early testnet Jul-Sep 2025, all upstream)

## Join Completeness
- Decoded vs dim-matchable diff: All zeros
- Missing decoded events (last 3 days): 0
- Orphan rows: 0

## Decode Quality
- Success rate: 96.93%
- Top failing events: Withdrawal, Swap, RedeemedDelegation

## Data Integrity
- NULL critical columns: All clean
- **Duplicates: 54 pairs (54 excess rows) across 5 dates (2026-02-10 to 2026-02-14)**
- Hash chain integrity: Verified

## Pipeline Health
- Recency watermark: 2026-04-04
- Health: OK (3 days stale)

## Triage

| Field | Value |
|-------|-------|
| **Severity** | MEDIUM |
| **Root Cause** | Self-reinforcing dupe fan-out, concentrated in a 5-day window (Feb 10-14) — likely a specific backfill or detection event |
| **Impact** | 54 excess rows, localized. Low cascade risk given small count |
| **Fix Type** | Operational (Snowflake dedup) |
| **Fix Command** | CTAS dedup → DELETE → INSERT on NEXTGEN_EVM_2XL |
| **Downstream Impact** | Re-validate token_transfers after dedup |
| **Verification** | Re-run Phase 4.2 full-history dupe check, expect 0 |

## Notes
Previous audit (2026-04-05) reported 0 dupes using limited-window check. Full-history scan found 54 pairs concentrated in Feb 10-14 2026. 43 date gaps are all upstream testnet-era gaps from Jul-Sep 2025.
