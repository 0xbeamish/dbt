# Decoded Events Validation: Plasma

**Date:** 2026-03-18
**Status:** PASS

## Coverage
- Date range: 2025-09-04 to 2026-03-18 (195 days)
- Total rows: 856,935,665 decoded / 868,929,770 source (98.62% decode coverage)
- Date gaps: 1 gap (2025-09-07) -- also missing in fact_events upstream, not a decoded_events issue

### Daily Row Count Comparison (Recent 7 Days)

| block_date | source_rows | decoded_rows | dim_matchable_rows | decoded_vs_matchable_diff |
|------------|-------------|--------------|--------------------|--------------------------:|
| 2026-03-18 | 48,150      | 42,568       | 42,568             | 0                         |
| 2026-03-17 | 449,401     | 401,576      | 401,576            | 0                         |
| 2026-03-16 | 445,065     | 399,682      | 399,682            | 0                         |
| 2026-03-15 | 371,627     | 324,493      | 324,493            | 0                         |
| 2026-03-14 | 418,782     | 371,335      | 371,335            | 0                         |
| 2026-03-13 | 488,729     | 445,109      | 445,109            | 0                         |
| 2026-03-12 | 468,085     | 424,248      | 424,248            | 0                         |
| 2026-03-11 | 454,166     | 410,416      | 410,416            | 0                         |

## Join Completeness
- Decoded vs dim-matchable diff: 0 on all dates
- Missing decoded events: 0
- Orphan rows: 0

## Decode Quality
- Success rate: 99.85% (1,740 failures out of 1,168,319 in last 3 days)
- Top failing events (last 7 days):

| Event Name             | Fail Count |
|------------------------|------------|
| CommitReportAccepted   | 3,509      |
| NftSettingsSet         | 154        |
| CCIPMessageSent        | 108        |
| AccountCreated         | 39         |
| FulfilledOrder         | 26         |
| ActionEvent            | 25         |
| Executed               | 12         |
| MessageSentViaApp      | 10         |
| Swapped                | 6          |
| ConfigSet              | 6          |

### Event Category Breakdown (Last 3 Days)

| Event Category  | Event Type         | Count   | Pct    |
|-----------------|--------------------|---------|--------|
| token_transfer  | erc20_transfer     | 555,189 | 47.52% |
| other           | other              | 360,600 | 30.86% |
| swap            | generic_swap       | 132,768 | 11.36% |
| approval        | single_approval    | 119,415 | 10.22% |
| token_transfer  | nonstandard_burn   | 345     | 0.03%  |
| approval        | all_approval       | 2       | 0.00%  |

## Data Integrity
- NULL critical columns: All clean (0 NULLs across transaction_hash, event_index, artemis_chain_id, block_date, decoded_log, decoded_log_status, source_row_hash, pre_enrichment_hash)
- Duplicates: 0
- Hash chain integrity: Verified (0 mismatches on 2026-03-17)

## Metadata
- Recency watermark: 2026-03-18 05:15:15.832
- Last synced: 2026-03-18 17:07:40.351
