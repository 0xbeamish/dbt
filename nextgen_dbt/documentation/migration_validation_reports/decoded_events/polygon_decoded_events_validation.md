# Decoded Events Validation: Polygon

**Date:** 2026-04-06
**Status:** FAIL
**Context:** Full-history dedup audit (#3623)

## Coverage
- Date range: 2020-05-30 to 2026-04-05 (2,119 days)
- Total rows: 42.3B decoded / 43.8B source (96.7% decode coverage)
- Date gaps: 18 (early 2020, upstream)

## Join Completeness
- Decoded vs dim-matchable diff: All zeros; 04-01 filled (140M backfilled)
- Missing decoded events (last 3 days): 0
- Orphan rows: 0

## Decode Quality
- Success rate: 82.11% (17.89% failure)
- Top failing events: TransferSingle/ERC-1155 (170,613,793), ApprovalForAll (1,149,831), Swap (969,519)
- Event categories (top 5):
  - other: 63.60%
  - erc20_transfer: 21.89%
  - single_approval: 13.51%
  - generic_swap: 0.88%
  - all_approval: 0.12%

## Data Integrity
- NULL critical columns: All clean
- **Duplicates: 915 pairs (915 excess rows) across 195 dates (2021-08-30 to 2026-03-14)**
- Hash chain integrity: Verified

## Pipeline Health
- Recency watermark: 2026-04-04
- Health: OK (1 day stale)

## Triage

| Field | Value |
|-------|-------|
| **Severity** | HIGH |
| **Root Cause** | Self-reinforcing dupe fan-out via existing_decoded LEFT JOIN. 195 dates affected spanning 4.5 years |
| **Impact** | 915 excess rows across 195 dates. Cascades to token_transfers if dupe rows match transfer events |
| **Fix Type** | Operational (Snowflake dedup) |
| **Fix Command** | CTAS dedup → DELETE → INSERT on NEXTGEN_EVM_3XL |
| **Downstream Impact** | Re-validate token_transfers after dedup |
| **Verification** | Re-run Phase 4.2 full-history dupe check, expect 0 |

## Notes
Previous audit (2026-04-05) reported 0 dupes; full-history scan found 915 pairs. 17.89% decode failure rate almost entirely from ERC-1155 TransferSingle (170.6M failures) — known UDF limitation. 18 date gaps in early 2020 are upstream.
