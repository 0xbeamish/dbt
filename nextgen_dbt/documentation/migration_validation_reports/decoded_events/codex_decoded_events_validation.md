# Decoded Events Validation: Codex

## Revision History
| Date | Status | Notes |
|------|--------|-------|
| 2026-03-28 | PASS | Full re-validation across all phases |
| 2026-03-18 | PASS | Initial validation |

**Date:** 2026-03-28
**Status:** PASS

## Coverage
- Date range: 2024-10-14 to 2026-03-25 (306 days)
- Total rows: 49,617 decoded / 51,375 source (96.58% decode coverage)
- Date gaps: 222 days (majority upstream source gaps)

## Join Completeness
- Decoded vs dim-matchable diff: 0 on all completed dates (latest partial day shows incremental lag)
- Missing decoded events: 0
- Orphan rows: 0

## Decode Quality
- Success rate: 100.0% (0 failures in 3-day window)

## Event Category Breakdown (Last 3 Days)

| Category | Type | Count | Pct |
|----------|------|-------|-----|
| token_transfer | erc20_transfer | 14 | 48.28% |
| other | other | 13 | 44.83% |
| approval | single_approval | 2 | 6.90% |

## Data Integrity
- NULL critical columns: All clean (0 NULLs across transaction_hash, event_index, artemis_chain_id, block_date, decoded_log, decoded_log_status, source_row_hash, pre_enrichment_hash)
- Duplicates: 0
- Hash chain integrity: Verified (0 mismatches)

## Metadata
- Recency watermark: 2026-03-26 14:15:17
- Last synced: 2026-03-27 13:12:55
