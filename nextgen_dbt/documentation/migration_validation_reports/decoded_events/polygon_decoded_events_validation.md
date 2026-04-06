# Decoded Events Validation: Polygon

**Date:** 2026-04-05
**Status:** WARN
**Context:** Post-detection grain refactor (PR #3601) revalidation + 6-day backfill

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
- Duplicates: 0
- Hash chain integrity: 0 mismatches

## Metadata
- Recency watermark: 2026-04-04 20:04:49
- Last synced: 2026-04-05 08:08:22

## Notes
WARN status due to 17.89% decode failure rate, almost entirely caused by ERC-1155 TransferSingle events (170.6M failures). This is a known UDF limitation with variable-length ABI encoding used by the ERC-1155 standard. 18 date gaps in early 2020 are upstream data gaps near chain genesis.
