# Decoded Events Validation: Monad

## Revision History
| Date | Status | Notes |
|------|--------|-------|
| 2026-03-28 | PASS | Full re-validation across all phases |
| 2026-03-18 | PASS | Initial validation |

**Date:** 2026-03-28
**Status:** PASS

## Coverage
- Date range: 2025-07-08 to 2026-03-25 (218 days)
- Total rows: 517,531,355 decoded / 831,760,713 source (62.22% decode coverage)
- Date gaps: 43 days (upstream source gaps)

## Join Completeness
- Decoded vs dim-matchable diff: 0 on all completed dates (latest partial day shows incremental lag)
- Missing decoded events: 0
- Orphan rows: 0

## Decode Quality
- Success rate: 96.9% (138,026 failures in 3-day window)

## Event Category Breakdown (Last 3 Days)

| Category | Type | Count | Pct |
|----------|------|-------|-----|
| other | other | 2,433,773 | 54.60% |
| token_transfer | erc20_transfer | 1,415,827 | 31.77% |
| approval | single_approval | 334,814 | 7.51% |

## Data Integrity
- NULL critical columns: All clean (0 NULLs across transaction_hash, event_index, artemis_chain_id, block_date, decoded_log, decoded_log_status, source_row_hash, pre_enrichment_hash)
- Duplicates: 0
- Hash chain integrity: Verified (0 mismatches)

## Metadata
- Recency watermark: 2026-03-26 14:15:17
- Last synced: 2026-03-27 13:12:55
