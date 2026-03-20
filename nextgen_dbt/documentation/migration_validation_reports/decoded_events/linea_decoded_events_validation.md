# Decoded Events Validation: Linea

**Date:** 2026-03-18
**Status:** PASS

## Coverage
- Date range: 2023-07-06 to 2026-03-18 (983 days)
- Total rows: 709,168,199 decoded / 788,436,896 source (89.95% decode coverage)
- Date gaps: None (4 dates in early history 2023-07-07 through 2023-07-10 have zero source events, so correctly absent from decoded output)

### Daily Row Counts (Recent 7 Days)

| Date       | Source Rows | Decoded Rows | Dim-Matchable | Decoded vs Matchable Diff |
|------------|-------------|--------------|---------------|---------------------------|
| 2026-03-18 |       8,177 |        7,312 |         7,312 |                         0 |
| 2026-03-17 |     112,486 |      105,475 |       105,475 |                         0 |
| 2026-03-16 |     131,685 |      123,984 |       123,984 |                         0 |
| 2026-03-15 |      97,614 |       90,776 |        90,776 |                         0 |
| 2026-03-14 |      67,116 |       61,610 |        61,610 |                         0 |
| 2026-03-13 |     116,366 |      109,029 |       109,029 |                         0 |
| 2026-03-12 |     106,197 |       99,570 |        99,570 |                         0 |
| 2026-03-11 |     113,900 |      107,342 |       107,342 |                         0 |

## Join Completeness
- Decoded vs dim-matchable diff: 0 on all dates
- Missing decoded events: 0
- Orphan rows: 0

## Decode Quality
- Success rate: 99.33% (2,181 failures out of 327,547 in last 3 days)
- Top failing events (last 7 days):

| Event Name           | Topic 0 (prefix)   | Fail Count |
|----------------------|---------------------|------------|
| CommitReportAccepted | 0xb967c9b9e1b7af9a | 2,438      |
| Swap                 | 0xbeee1e6e7fe307dd | 1,804      |
| Message              | 0x5c0bf6ba470f83fe |    34      |
| NftSettingsSet       | 0xb566e9ef526dad3c |    21      |
| Executed             | 0x5b99554095b82fa9 |    21      |
| Start                | 0xb3270f5ab64f518b |    18      |
| RedeemLocalCallback  | 0xc7379a02e530fbd0 |    17      |
| TokensStaked         | 0x540cd34f06460fd6 |    12      |
| FulfilledOrder       | 0x1ba5b6ed65699465 |    11      |
| IntentFinished       | 0xf99f9cd5a088d5da |    10      |

### Event Category Breakdown (Last 3 Days)

| Category       | Type              |     Count |   Pct |
|----------------|-------------------|-----------|-------|
| token_transfer | erc20_transfer    | 136,669   | 41.73 |
| other          | other             | 136,469   | 41.66 |
| swap           | generic_swap      |  37,780   | 11.53 |
| approval       | single_approval   |  16,388   |  5.00 |
| token_transfer | nonstandard_burn  |     126   |  0.04 |
| approval       | all_approval      |     115   |  0.04 |

## Data Integrity
- NULL critical columns: All clean (0 NULLs across transaction_hash, event_index, artemis_chain_id, block_date, decoded_log, decoded_log_status, source_row_hash, pre_enrichment_hash)
- Duplicates: 0
- Hash chain integrity: Verified (0 mismatches)

## Metadata
- Recency watermark: 2026-03-18 05:15:15.832
- Last synced: 2026-03-18 17:07:40.351
