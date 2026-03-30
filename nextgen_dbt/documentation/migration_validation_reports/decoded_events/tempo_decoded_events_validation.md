# Decoded Events Validation: Tempo

## Revision History
| Date | Status | Notes |
|------|--------|-------|
| 2026-03-28 | PASS | Full re-validation across all phases |
| 2026-03-18 | PASS | Initial v2 schema validation |

**Date:** 2026-03-28
**Status:** PASS

## Coverage
- Date range: 2026-01-16 to 2026-03-27 (70 days)
- Total rows: 3,306,233 decoded / 3,541,722 source (93.35% decode coverage)
- Date gaps: 1 days (upstream source gaps)

## Join Completeness
- Decoded vs dim-matchable diff: 0 on all completed dates (latest partial day shows incremental lag)
- Missing decoded events: 0
- Orphan rows: 0

## Decode Quality
- Success rate: 99.78% (267 failures in 3-day window)

## Event Category Breakdown (Last 3 Days)

| Category | Type | Count | Pct |
|----------|------|-------|-----|
| token_transfer | erc20_transfer | 93,236 | 75.94% |
| other | other | 19,184 | 15.62% |
| approval | single_approval | 9,881 | 8.05% |

## Data Integrity
- NULL critical columns: All clean (0 NULLs across transaction_hash, event_index, artemis_chain_id, block_date, decoded_log, decoded_log_status, source_row_hash, pre_enrichment_hash)
- Duplicates: 0
- Hash chain integrity: Verified (0 mismatches)

## Metadata
- Recency watermark: 2026-03-26 14:15:17
- Last synced: 2026-03-27 13:12:55
