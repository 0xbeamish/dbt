# Decoded Events Validation: Abstract

**Date:** 2026-03-18
**Status:** PASS

## Coverage
- Date range: 2024-10-25 to 2026-03-17 (505 days)
- Total rows: 954,140,083 decoded / 1,137,288,187 source (83.9% decode coverage)
- Date gaps: 4 early dates missing (2024-10-26 through 2024-10-29) -- confirmed upstream gap in fact_events, not a decoded_events issue

## Daily Row Counts (Last 7 Days)

| Date       | Source Rows | Decoded Rows | Dim-Matchable | Decoded vs Matchable Diff |
|------------|-------------|--------------|---------------|---------------------------|
| 2026-03-17 | 94,294      | 77,796       | 77,796        | 0                         |
| 2026-03-16 | 2,151,455   | 1,629,457    | 1,629,457     | 0                         |
| 2026-03-15 | 1,974,023   | 1,430,616    | 1,430,616     | 0                         |
| 2026-03-14 | 1,909,363   | 1,385,902    | 1,385,902     | 0                         |
| 2026-03-13 | 2,116,047   | 1,534,170    | 1,534,170     | 0                         |
| 2026-03-12 | 2,395,253   | 1,729,243    | 1,729,243     | 0                         |
| 2026-03-11 | 2,609,270   | 1,923,961    | 1,923,961     | 0                         |

## Join Completeness
- Decoded vs dim-matchable diff: 0 on all dates
- Missing decoded events: 0 (all dim-matchable source rows have corresponding decoded rows)
- Orphan rows: 0

## Decode Quality
- Success rate: 100.00% (103 failures out of 3,137,869 rows in last 3 days)
- Top failing events (last 7 days):
  - Swapped (313 failures)
  - Executed (21 failures)
  - DomainTransferred (19 failures)
  - MetadataSet (12 failures)
  - NewFeedback (10 failures)
  - Authorized (4 failures)

## Event Category Breakdown (Last 3 Days)

| Category       | Type             | Count     | Pct    |
|----------------|------------------|-----------|--------|
| token_transfer | erc20_transfer   | 2,249,037 | 71.67% |
| other          | other            | 832,018   | 26.52% |
| swap           | generic_swap     | 32,293    | 1.03%  |
| approval       | single_approval  | 23,275    | 0.74%  |
| approval       | all_approval     | 1,246     | 0.04%  |

## Data Integrity
- NULL critical columns: All clean (0 NULLs across transaction_hash, event_index, artemis_chain_id, block_date, decoded_log, decoded_log_status, source_row_hash, pre_enrichment_hash)
- Duplicates: 0
- Hash chain integrity: Verified (0 mismatches)

## Metadata
- Recency watermark: 2026-03-18 05:15:15.832
- Last synced: 2026-03-18 17:07:40.351
