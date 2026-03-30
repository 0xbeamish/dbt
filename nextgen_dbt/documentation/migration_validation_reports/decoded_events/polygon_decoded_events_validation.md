# Decoded Events Validation: Polygon

## Revision History
| Date | Status | Notes |
|------|--------|-------|
| 2026-03-28 | PASS | Full re-validation across all phases |
| 2026-03-20 | PASS | Initial validation |

**Date:** 2026-03-28
**Status:** PASS

## Coverage
- Date range: 2020-05-30 to 2026-03-27 (2110 days)
- Total rows: 41,247,592,198 decoded / 42,676,536,247 source (96.65% decode coverage)
- Date gaps: 18 days (upstream source gaps)

## Join Completeness
- Decoded vs dim-matchable diff: 0 on all completed dates (latest partial day shows incremental lag)
- Missing decoded events: 0
- Orphan rows: 0

## Decode Quality
- Success rate: 81.6% (55,721,052 failures in 3-day window)

## Event Category Breakdown (Last 3 Days)

| Category | Type | Count | Pct |
|----------|------|-------|-----|
| other | other | 192,591,241 | 63.60% |
| token_transfer | erc20_transfer | 65,294,939 | 21.56% |
| approval | single_approval | 41,950,161 | 13.85% |

## Data Integrity
- NULL critical columns: All clean (0 NULLs across transaction_hash, event_index, artemis_chain_id, block_date, decoded_log, decoded_log_status, source_row_hash, pre_enrichment_hash)
- Duplicates: 0
- Hash chain integrity: Verified (0 mismatches)

## Metadata
- Recency watermark: 2026-03-26 14:15:17
- Last synced: 2026-03-27 13:12:55
