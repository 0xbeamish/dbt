# Decoded Events Validation: Base

## Revision History
| Date | Status | Notes |
|------|--------|-------|
| 2026-03-28 | PASS | Full re-validation across all phases |
| 2026-03-20 | PASS | Initial validation |

**Date:** 2026-03-28
**Status:** PASS

## Coverage
- Date range: 2023-06-15 to 2026-03-26 (1001 days)
- Total rows: 21,864,327,727 decoded / 22,862,785,751 source (95.63% decode coverage)
- Date gaps: 15 days (upstream source gaps)

## Join Completeness
- Decoded vs dim-matchable diff: 0 on all completed dates (latest partial day shows incremental lag)
- Missing decoded events: 0
- Orphan rows: 0

## Decode Quality
- Success rate: 97.43% (2,428,171 failures in 3-day window)

## Event Category Breakdown (Last 3 Days)

| Category | Type | Count | Pct |
|----------|------|-------|-----|
| other | other | 49,954,917 | 52.95% |
| token_transfer | erc20_transfer | 32,988,582 | 34.97% |
| approval | single_approval | 8,093,568 | 8.58% |

## Data Integrity
- NULL critical columns: All clean (0 NULLs across transaction_hash, event_index, artemis_chain_id, block_date, decoded_log, decoded_log_status, source_row_hash, pre_enrichment_hash)
- Duplicates: 0
- Hash chain integrity: Verified (0 mismatches)

## Metadata
- Recency watermark: 2026-03-26 14:15:17
- Last synced: 2026-03-27 13:12:55
