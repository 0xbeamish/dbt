# Decoded Events: Scenario Analysis for Runtime Filter Adaptation

This document analyzes how `fact_evm_decoded_events` handles various operational scenarios to ensure correctness and identify edge cases.

## System Overview

### Components

1. **Registry** (`int_evm_chain_event_registry`): Tracks all `(artemis_chain_id, topic_0, indexed_topic_count)` combinations ever processed
2. **Main Model** (`fact_evm_decoded_events`): Decodes EVM event logs with runtime filter adaptation
3. **Post-hook** (`update_evm_chain_event_registry`): Incrementally updates registry after each run

### Runtime Filter Adaptation Logic

The model uses LEFT JOINs to classify events at query runtime:

| Classification | Condition | Filter Behavior |
|----------------|-----------|-----------------|
| NEW_CHAIN | `ec.artemis_chain_id IS NULL` | Full historical load |
| NEW_EVENT | `ec.artemis_chain_id IS NOT NULL AND ees.topic_0 IS NULL` | Full historical load |
| FORCED_CHAIN | `fc.chain IS NOT NULL` | Full historical load |
| FORCED_EVENT | `topic_0 IN (forced_list)` | Full historical load |
| EXISTING | All JOINs match, no forced flags | Lookback window only |

### Two-Stage Hash Filtering

1. **Pre-UDF filter**: Compares `pre_enrichment_hash` (upstream + dimension + UDF version)
2. **Post-UDF filter**: Compares `source_row_hash` (pre_enrichment_hash + decoded output)

Rows only processed if hashes differ from existing data.

---

## Scenario Analysis

### Standard Scenarios

#### Scenario 1: All chains present, all events in registry
- **Setup**: Registry contains all chain+event combinations currently in source
- **Behavior**:
  - LEFT JOINs match → EXISTING classification
  - Lookback filter applied
  - Hash filtering skips unchanged rows
- **Result**: Only recent changed data processed
- **Status**: ✅ Works correctly

#### Scenario 2: New event added to dim_events_silver
- **Setup**: New event signature added to dimension table, historical occurrences exist in source
- **Behavior**:
  - Event not in registry (never decoded before)
  - LEFT JOIN to `existing_event_signatures`: `ees.topic_0 IS NULL`
  - Classification: NEW_EVENT
  - Full historical load triggered
  - INNER JOIN to dim_events_silver now passes
- **Result**: Full historical backfill for new event across all chains
- **Status**: ✅ Works correctly

#### Scenario 3: New chain detected, no new events
- **Setup**: New blockchain added to source, uses existing event signatures
- **Behavior**:
  - LEFT JOIN to `existing_chains`: `ec.artemis_chain_id IS NULL`
  - Classification: NEW_CHAIN
  - Full historical load for all events on this chain
  - INNER JOIN filters to known signatures only
- **Result**: Complete decode of new chain's history
- **Status**: ✅ Works correctly

#### Scenario 4: New chain with chain-specific events
- **Setup**: New chain has events that only exist on this chain
- **Behavior**:
  - NEW_CHAIN triggers full historical load
  - If chain-specific events are in dim_events_silver → decoded
  - If not in dim_events_silver → filtered out (expected behavior)
- **Result**: Correct handling based on dim_events_silver coverage
- **Status**: ✅ Works correctly

---

### Edge Cases

#### Edge Case 5: Late-arriving data outside lookback window
- **Setup**: `block_date = 10 days ago`, `ingested_at = today`, `lookback_days = 3`
- **Behavior**:
  - For EXISTING chain+event: lookback filter on `block_date`
  - Filter: `block_date >= dateadd(day, -3, sysdate())` → fails
- **Result**: Data is missed
- **Status**: ⚠️ Known limitation
- **Mitigation**:
  - Use longer lookback window
  - Periodic forced reprocess
  - Consider `ingested_at` filtering (see discussion below)

#### Edge Case 6: Data correction outside lookback window
- **Setup**: Upstream fixes a row from 30 days ago, `lookback_days = 3`
- **Behavior**:
  - EXISTING classification → lookback filter applied
  - Old data excluded by filter
- **Result**: Correction never propagates
- **Status**: ⚠️ Known limitation
- **Mitigation**: Use `force_full_events` or `force_full_chains` for specific corrections

#### Edge Case 7: UDF version changes
- **Setup**: `decode_udf_version` var changes (e.g., v5.0 → v5.1)
- **Behavior**:
  - `pre_enrichment_hash` includes UDF version
  - All hashes in lookback window differ
  - All rows reprocessed through new UDF
- **Result**: Lookback window reprocessed with new UDF
- **Status**: ✅ Works correctly (within lookback window)
- **Note**: Historical data outside lookback requires forced reprocess

#### Edge Case 8: Same topic_0, different indexed_topic_count
- **Setup**: Event signature varies by indexed parameter count (e.g., different contract implementations)
- **Behavior**:
  - Registry keys on `(chain, topic_0, indexed_topic_count)`
  - New variant has no registry entry
  - Treated as NEW_EVENT → full historical load
- **Result**: Each variant handled independently
- **Status**: ✅ Works correctly

#### Edge Case 9: Fresh start (empty registry)
- **Setup**: First run, registry has no entries
- **Behavior**:
  - All chains → NEW_CHAIN classification
  - Full historical load for everything
  - INNER JOIN to dim_events_silver filters to known signatures
- **Result**: Complete initial load
- **Status**: ✅ Works correctly

#### Edge Case 10: dim_events_silver entry removed
- **Setup**: Event signature was in dimension, now removed (e.g., incorrect ABI)
- **Behavior**:
  - Event still in registry (was previously processed)
  - EXISTING classification, lookback filter applied
  - INNER JOIN to dim_events_silver fails → event filtered out
  - No new rows decoded for this event
  - Registry unchanged (stale metadata)
- **Result**: Event no longer decoded, registry has stale entry
- **Status**: ✅ Works correctly (stale registry entry is harmless)

#### Edge Case 11: Post-hook fails but main model succeeds
- **Setup**: decoded_events MERGE succeeds, registry update fails
- **Behavior**:
  - New data in decoded_events
  - Registry not updated with new chain+event combinations
  - Next run: some events incorrectly classified as NEW_EVENT
  - Would trigger unnecessary full historical loads
- **Result**: Inefficient but correct data
- **Status**: ⚠️ Potential inefficiency
- **Mitigation**: Rebuild registry with `dbt run -s int_evm_chain_event_registry --vars '{"allow_full_refresh_registries": true}'`

#### Edge Case 12: Registry manually edited (rows deleted)
- **Setup**: Operator deletes registry entries
- **Behavior**:
  - Deleted combinations classified as NEW_CHAIN or NEW_EVENT
  - Full historical load triggered
- **Result**: Inefficient but correct - data reprocessed
- **Status**: ✅ Self-healing

#### Edge Case 13: decoded_events rows deleted but registry unchanged
- **Setup**: Data deleted from decoded_events, registry still has entries
- **Behavior**:
  - Registry shows events that no longer exist
  - EXISTING classification, lookback filter applied
  - Only recent data reprocessed
- **Result**: Historical deletions not restored automatically
- **Status**: ⚠️ Manual intervention required for historical restore
- **Mitigation**: Use `force_full_chains` or `force_full_events`

#### Edge Case 14: NULL or malformed topic_0 in source
- **Setup**: Source has rows with NULL topic_0
- **Behavior**:
  - LEFT JOIN to existing_event_signatures: NULL != any value → no match
  - Treated as NEW_EVENT forever
  - INNER JOIN to dim_events_silver: NULL won't match → filtered out
- **Result**: Malformed data filtered out
- **Status**: ✅ Works correctly (bad data excluded)

#### Edge Case 15: Full refresh of decoded_events with existing registry
- **Setup**: `decoded_events` is full-refreshed (rebuilt from scratch), registry has existing entries
- **Behavior**:
  - All rows in decoded_events get new `processed_at = current_timestamp`
  - Post-hook sees all rows as "new" (processed_at > registry's max)
  - MERGE adds counts: `occurrence_count = target + source`
  - `first_seen_at` preserved (not updated on match)
  - `last_seen_at` updated correctly via GREATEST
- **Result**:
  - `occurrence_count`: ⚠️ Inflated (doubled) - informational only, not used for classification
  - `first_seen_at`: ✅ Preserved from original (may be stale if historical data corrected)
  - `last_seen_at`: ✅ Correct
  - Runtime classification: ✅ Unaffected (only uses key columns)
- **Status**: ⚠️ Partial - occurrence_count approximate, classification correct
- **Mitigation**: Rebuild registry if accurate counts needed:
  ```bash
  dbt run -s int_evm_chain_event_registry --vars '{"allow_full_refresh_registries": true}'
  ```

---

## Risk Summary

| Risk Level | Scenario | Impact | Mitigation |
|------------|----------|--------|------------|
| ⚠️ Medium | Late-arriving data | Data missed | Longer lookback, ingested_at filtering |
| ⚠️ Medium | Corrections outside lookback | Updates missed | Force flags |
| ⚠️ Low | Post-hook failure | Inefficient reprocessing | Registry rebuild |
| ⚠️ Low | Full refresh of decoded_events | Inflated occurrence_count (informational only) | Registry rebuild if accurate counts needed |
| ✅ None | New chains/events | Automatic full backfill | Built-in |
| ✅ None | UDF version change | Automatic reprocess | Built-in (lookback only) |
| ✅ None | Registry corruption | Self-healing | Built-in |

---

## Recommendations

1. **Lookback window sizing**: Set `lookback_days` > maximum expected ingestion lag
2. **Monitoring**: Alert on NEW_CHAIN/NEW_EVENT detections for visibility
3. **Periodic maintenance**: Consider scheduled `force_full_chains` for critical chains
4. **Registry rebuild**: After post-hook failure OR full refresh of decoded_events, run:
   ```bash
   dbt run -s int_evm_chain_event_registry --vars '{"allow_full_refresh_registries": true}'
   ```
   This resets `occurrence_count` to accurate values. Note: Only needed if accurate counts matter; runtime classification is unaffected.

---

## Related Files

- Model: `models/core/evm/fact_evm_decoded_events.sql`
- Registry: `models/registries/int_evm_chain_event_registry.sql`
- Post-hook: `macros/registries/update_evm_chain_event_registry.sql`
- Filter macro: `macros/incremental/build_chain_event_date_cte_filter.sql`
