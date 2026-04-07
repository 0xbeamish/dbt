# Decoded Events Validation: BSC

**Date:** 2026-04-06
**Status:** FAIL
**Context:** Full-history dedup audit (#3623)

## Coverage
- Date range: 2020-08-29 to 2026-04-05 (2,046 days)
- Total rows: 44.0B decoded / 46.5B source (94.7% decode coverage)
- Date gaps: None

## Join Completeness
- Decoded vs dim-matchable diff: Near-zero (+2 on 03-31), 04-01 filled (55.9M rows)
- Missing decoded events (last 3 days): 0
- Orphan rows: 0

## Decode Quality
- Success rate: 97.65% (2.35% failure)
- Top failing events: Withdrawal (4,452,590), Swap (3,998,027), TransferSingle (343,097), RewardAdded (57,042)
- Event categories (top 5):
  - erc20_transfer: 54.38%
  - other: 19.53%
  - single_approval: 13.74%
  - generic_swap: 12.35%

## Data Integrity
- NULL critical columns: All clean
- **Duplicates: 2,807 pairs (2,807 excess rows) across 285 dates (2021-06-11 to 2026-03-31)**
- Hash chain integrity: Verified

## Pipeline Health
- Recency watermark: 2026-04-04
- Health: OK (1 day stale)

## Triage

| Field | Value |
|-------|-------|
| **Severity** | HIGH |
| **Root Cause** | Self-reinforcing dupe fan-out via existing_decoded LEFT JOIN. Widest date spread of all chains (285 dates over ~5 years) |
| **Impact** | 2,807 excess rows across 285 dates. Cascades to token_transfers if dupe rows match transfer events |
| **Fix Type** | Operational (Snowflake dedup) |
| **Fix Command** | CTAS dedup → DELETE → INSERT on NEXTGEN_EVM_3XL |
| **Downstream Impact** | Re-validate token_transfers after dedup |
| **Verification** | Re-run Phase 4.2 full-history dupe check, expect 0 |

## Notes
Previous audit (2026-04-05) found only 2 dupes in limited window; full-history scan revealed 2,807 pairs — widest date spread of all chains (285 dates). Second-largest chain by volume (44.0B decoded rows). Withdrawal is the top failure event, driven by high WBNB unwrap volume.
