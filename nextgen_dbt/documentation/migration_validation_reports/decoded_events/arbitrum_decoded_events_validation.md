# Decoded Events Validation: Arbitrum

**Date:** 2026-04-06
**Status:** FAIL
**Context:** Full-history dedup audit (#3623)

## Coverage
- Date range: 2021-05-29 to 2026-04-04 (1,772 days)
- Total rows: 6.67B decoded / 7.07B source (94.3% decode coverage)
- Date gaps: None

## Join Completeness
- Decoded vs dim-matchable diff: All zeros, 04-01 filled
- Missing decoded events (last 3 days): 0
- Orphan rows: 0

## Decode Quality
- Success rate: 91.87% (8.13% failure)
- Top failing events: Swap (1,170,019), EventLog1 (803,017), EventLog2 (225,296), ParameterUpdated (61,866), TransferSingle (56,444)
- Event categories (top 5):
  - erc20_transfer: 53.70%
  - other: 30.15%
  - generic_swap: 9.29%
  - single_approval: 6.60%

## Data Integrity
- NULL critical columns: All clean
- **Duplicates: 3,132 pairs (3,132 excess rows) across 108 dates (2023-08-11 to 2026-02-02)**
- Hash chain integrity: Verified

## Pipeline Health
- Recency watermark: 2026-04-04
- Health: OK (2 days stale)

## Triage

| Field | Value |
|-------|-------|
| **Severity** | HIGH |
| **Root Cause** | Self-reinforcing dupe fan-out via existing_decoded LEFT JOIN. Full-history scan revealed dupes missed by prior limited-window checks |
| **Impact** | 3,132 excess rows across 108 dates. Cascades to token_transfers if dupe rows match transfer events |
| **Fix Type** | Operational (Snowflake dedup) |
| **Fix Command** | CTAS dedup → DELETE → INSERT on NEXTGEN_EVM_3XL |
| **Downstream Impact** | Re-validate token_transfers after dedup |
| **Verification** | Re-run Phase 4.2 full-history dupe check, expect 0 |

## Notes
Previous audit (2026-04-05) reported 0 dupes using limited-window check. Full-history scan found 3,132 pairs spanning 108 dates. All dupes are exactly 2x (no triple+ dupes). Higher decode failure rate (8.13%) driven by Swap and Stylus EventLog1/EventLog2 events.
