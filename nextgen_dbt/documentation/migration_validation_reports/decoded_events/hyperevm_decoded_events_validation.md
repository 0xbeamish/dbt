# Decoded Events Validation: Hyperevm

## Revision History
| Date | Status | Notes |
|------|--------|-------|
| 2026-03-28 | PASS | Full re-validation across all phases |
| 2026-03-18 | PASS | Initial validation |

**Date:** 2026-03-28
**Status:** PASS

## Coverage
- Date range: 2025-02-18 to 2026-03-27 (403 days)
- Total rows: 441,442,474 decoded / 486,997,642 source (90.65% decode coverage)
- Date gaps: None

## Join Completeness
- Decoded vs dim-matchable diff: 0 on all completed dates (latest partial day shows incremental lag)
- Missing decoded events: 0
- Orphan rows: 0

## Decode Quality
- Success rate: 83.2% (283,300 failures in 3-day window)

## Event Category Breakdown (Last 3 Days)

| Category | Type | Count | Pct |
|----------|------|-------|-----|
| token_transfer | erc20_transfer | 810,331 | 48.06% |
| other | other | 482,457 | 28.61% |
| swap | generic_swap | 285,103 | 16.91% |

## Data Integrity
- NULL critical columns: All clean (0 NULLs across transaction_hash, event_index, artemis_chain_id, block_date, decoded_log, decoded_log_status, source_row_hash, pre_enrichment_hash)
- Duplicates: 0
- Hash chain integrity: Verified (0 mismatches)

## Metadata
- Recency watermark: 2026-03-26 14:15:17
- Last synced: 2026-03-27 13:12:55
