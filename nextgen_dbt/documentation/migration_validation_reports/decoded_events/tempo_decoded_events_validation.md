# Decoded Events Validation: Tempo

## Revision History
| Date | Status | Notes |
|------|--------|-------|
| 2026-03-28 | PASS | Full revalidation — all phases clean |
| 2026-03-18 | PASS | Initial v2 schema validation |

**Date:** 2026-03-28
**Status:** PASS

## Coverage
- Date range: 2026-01-16 to 2026-03-27 (70 days)
- Total rows: 3,306,233 decoded / 3,541,722 source (93.4% decode coverage)
- Date gaps: 1 (2026-01-18) — inherited from upstream fact_events

## Join Completeness
- Missing decoded events: 0
- Orphan rows: 0

## Decode Quality
- Success rate: 99.78% (267 failures out of 122,783 in 3-day window)
- Override path exercised: Yes (Tempo has `additional_chain_metadata:decoded_event_data` for TIP-20 events)

## Data Integrity
- NULL critical columns: All clean (0 NULLs across tx_hash, event_index, block_date, decoded_log, decoded_log_status, source_row_hash)
- Duplicates: 0
- Hash chain integrity: Verified

## Metadata
- Recency watermark: 2026-03-26 14:15:17
- Last synced: 2026-03-27 13:12:55

## Legacy Comparison
- compare_to_legacy test: PASS (vs fact_tempo_decoded_events, 3-day lookback)
- Columns verified: contract_address, block_timestamp, decoded_log_status, decoded_log (variant/HASH)

## Notes
- Decode coverage 93.4% (down from 98% at initial validation — growth in unmatched event signatures as chain matures)
- First chain validated on v2 schema (classifications decoupled from base table)
