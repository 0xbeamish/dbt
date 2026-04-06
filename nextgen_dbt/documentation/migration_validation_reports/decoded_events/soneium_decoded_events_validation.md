# Decoded Events Validation: Soneium

**Date:** 2026-04-05
**Status:** PASS
**Context:** Post-detection grain refactor (PR #3601) revalidation + 6-day backfill

## Coverage
- Date range: 2024-12-03 to 2026-04-04 (486 days)
- Total rows: 1.09B decoded / 1.22B source (89.5% decode coverage)
- Date gaps: 2 (2024-12-05, 2024-12-07 — upstream gaps)

## Join Completeness
- Decoded vs dim-matchable diff: All zeros across daily diff; 04-01 filled
- Missing decoded events (last 3 days): 0
- Orphan rows: 0

## Decode Quality
- Success rate: 89.18% (10.82% failure)
- Top failing events: Withdrawal (2,170K), Swap (413K), AccountCreated (189K), ApprovalForAll (5.7K)
- Event categories (top 5):
  - other: 49.7%
  - erc20_transfer: 31.6%
  - generic_swap: 14.1%
  - single_approval: 4.6%
  - all_approval: 0.03%

## Data Integrity
- NULL critical columns: All clean (9.18M NULL-safe checked)
- Duplicates: 0
- Hash chain integrity: 0 mismatches

## Metadata
- Recency watermark: synced_through_ts = 2026-04-04 20:04:49
- Last synced: 2026-04-05 08:08:22

## Notes
10.8% decode failure rate driven primarily by Withdrawal and Swap events encountering UDF decode issues. These are known problematic signatures where the ABI decode UDF cannot reliably parse non-standard parameter encodings.
