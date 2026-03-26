# Decoded Events & Token Transfers: delete+insert Migration

**Date:** 2026-03-17
**Status:** ✅ COMPLETED -- Implementation complete, merged as PR #3397. delete+insert strategy live in production.
**PR:** #3397

---

## Summary

Migrated `fact_evm_decoded_events` and `fact_evm_token_transfers` from MERGE with row-level unique keys to delete+insert with partition-level keys `(artemis_chain_id, block_date)`. Added chain-level metadata recency, config-driven event classification, config-driven chain enablement, output schema trimming, and `only_run_chains` support for chain-by-chain rollout.

## Problem

- **Scale:** Source table `GOLD.EVM.FACT_EVENTS` has 168.5B rows (26 TB, 23 active chains, ~333M events/day). MERGE with row-level unique keys does not scale.
- **Stale references:** decoded_events referenced `has_override`, `override_event_type`, `override_decoded_log` — columns that existed in per-chain Gold models but were removed during the unified table migration.
- **No chain-level control:** Both models lacked `only_run_chains` support, essential for processing 168.5B rows chain-by-chain.
- **Global metadata watermark:** A single `synced_through_ts` per (dimension, consumer) meant chain-scoped runs would hide unprocessed events for other chains.
- **Hardcoded extraction:** Token transfer extraction used hardcoded `event_name` string matching (Transfer/Issue/Redeem CASE statements).

## Changes

### Files Modified (11) + Created (3)

| File | Change |
|------|--------|
| `macros/config/event_classification_config.sql` | **NEW** — Maps event_name → (event_category, event_type) |
| `macros/config/token_transfer_extraction_config.sql` | **NEW** — Maps event_type → extraction rules (from/to/amount SQL expressions) |
| `macros/sql_operations/build_token_transfer_extraction.sql` | **NEW** — Generates CASE SQL from extraction config |
| `models/dimensions/events_metadata/bronze/bronze_events_metadata.sql` | Added event_category, event_type computed from config; added merge_exclude_columns |
| `models/dimensions/events_metadata/silver/silver_events_metadata.sql` | Included event_category, event_type in attribute_hash → SCD2 change propagation |
| `models/dimensions/events_metadata/gold/gold_events_metadata.sql` | Pass through event_category/event_type; **dropped** is_token_transfer, is_approval, is_swap booleans |
| `models/dimensions/events_metadata/gold/schema.yml` | Updated tests: removed boolean tests, added event_category/event_type |
| `models/registries/int_metadata_recency.sql` | Chain-level tracking: artemis_chain_id in unique_key, one row per active chain |
| `models/registries/int_metadata_recency_schema.yml` | Updated uniqueness test and column descriptions |
| `macros/registries/update_metadata_recency.sql` | Accepts processed_chains parameter; scoped UPDATE |
| `macros/config/evm_chains_config.sql` | Added `decoded_events_enabled_chains()` macro for config-driven chain control |
| `macros/incremental/build_chain_event_date_cte_filter.sql` | Added only_run_chains parameter, chain-level recency queries |
| `macros/incremental/build_chain_event_date_pred_filter.sql` | Added only_run_chains parameter, updated for delete+insert |
| `models/core/evm/fact_evm_decoded_events.sql` | Full rewrite (see below) — enabled, group evm_core |
| `models/core/evm/fact_evm_token_transfers.sql` | Full rewrite (see below) — disabled, group evm_core |
| `models/_groups.yml` | Added evm_core group definition |

### Decoded Events (`fact_evm_decoded_events`)

**Config:**
- `unique_key=["artemis_chain_id", "block_date"]` (was row-level)
- `incremental_strategy="delete+insert"` (was MERGE)
- `enabled=true` (overrides dbt_project.yml disabled state)
- `group="evm_core"`
- Post-hooks: `set_clustering_key` + `update_metadata_recency` (with chain-scoped update)

**Architecture — Hybrid Pass-Through:**

The model emits ALL rows for affected partitions (required by delete+insert) but only invokes the UDF on rows that actually need decoding. Unchanged rows carry forward existing values via LEFT JOIN to `{{ this }}`.

```
fact_evm_events (source)
  → INNER JOIN gold_events_metadata (only known signatures)
  → compute pre_enrichment_hash
  → LEFT JOIN existing_decoded (from {{ this }}, same partition scope)
  → needs_decode = (no existing match OR hash changed)
  → IFF(needs_decode, override_or_UDF, existing_decoded_log)
  → ALL rows emitted → staging → delete+insert at partition level
```

**4 CTEs (down from 6):**

1. `existing_decoded` — Cache from target: tx_hash, event_index, chain_id, pre_enrichment_hash, decoded_log, decoded_log_status
2. `events_with_dim` — Source + dim join + classification + pre_enrichment_hash
3. `decode_decision` — LEFT JOIN to existing, compute needs_decode boolean
4. `final_decoded` — Conditional UDF: pass-through → override → UDF call

**Override Handling:**
Inline VARIANT check replaces stale top-level columns:
```sql
CASE
  WHEN not needs_decode THEN existing_decoded_log
  WHEN additional_chain_metadata:decoded_event_data IS NOT NULL
    THEN additional_chain_metadata:decoded_event_data:decoded_log
  ELSE _udf_result[0]
END
```

**Event Detection:**
Runs at model level BEFORE `{{ config() }}` block. Detected topic_0s flow to BOTH the pred filter (via `all_backfill_events`) and CTE filter — ensuring DELETE+INSERT alignment for historical dates.

### Token Transfers (`fact_evm_token_transfers`)

**Config:**
- `unique_key=["artemis_chain_id", "block_date"]` (was row-level)
- `incremental_strategy="delete+insert"` (was MERGE)
- `enabled=false` (disabled until decoded_events is validated)
- `group="evm_core"`

**Simplifications:**
- **Removed** `downstream_hashes` CTE — no target table scan (forward-only model)
- **Removed** `filtered_transfers` CTE — no hash dedup needed
- Config-driven extraction via `build_token_transfer_extraction()` macro
- Filter: `WHERE event_category = 'token_transfer'` (replaces boolean `is_token_transfer`)
- `transfer_category` (mint/burn/transfer) replaces `is_mint`/`is_burn` booleans

### Event Classification (Three-Column Design)

| Column | Level | Where | Example Values |
|--------|-------|-------|---------------|
| `event_category` | Per signature | Dim (Bronze→Silver→Gold) | `token_transfer`, `approval`, `swap`, `other` |
| `event_type` | Per signature | Dim (Bronze→Silver→Gold) | `erc20_transfer`, `nonstandard_mint`, `nonstandard_burn` |
| `transfer_category` | Per row | token_transfers model | `mint`, `burn`, `transfer` |

Classification computed at Bronze → included in Silver attribute_hash → SCD2 propagation. Config change → recompile → Bronze run → new hash → Silver SCD2 version → effective_start_ts → metadata_recency detects → decoded_events re-processes.

### Chain-Level Metadata Recency

`int_metadata_recency` schema: `(dimension_name, consumer_model, artemis_chain_id) → synced_through_ts, last_synced_at`

- One row per active chain per consumer-dimension pair
- `only_run_chains=['ethereum']` → queries ethereum's watermark → detects events since ethereum's last sync → post-hook updates only ethereum's row
- Full run → queries MIN(watermark) across all chains → detects globally → updates all rows

## Output Schema (Trimmed)

The decoded_events output is trimmed for storage efficiency. Heavy/internal columns available via JOIN to upstream:

**25 output columns:**

| Column | Type | Notes |
|--------|------|-------|
| `block_number` | NUMBER | |
| `block_timestamp` | TIMESTAMP_NTZ | |
| `block_date` | DATE | Partition key |
| `transaction_hash` | VARCHAR | |
| `transaction_index` | NUMBER | |
| `event_index` | NUMBER | |
| `contract_address` | VARCHAR | |
| `topic_0` | VARCHAR | Event signature hash |
| `tx_to_address` | VARCHAR | |
| `tx_from_address` | VARCHAR | |
| `artemis_chain_id` | VARCHAR | Partition key |
| `chain` | VARCHAR | Readable chain name |
| `vm_type` | VARCHAR | Always 'evm' |
| `source_system` | VARCHAR | |
| `ingested_at` | TIMESTAMP_NTZ | |
| `upstream_source_row_hash` | VARCHAR | Hash chain link to `fact_evm_events.source_row_hash` |
| `indexed_topic_count` | NUMBER | For signature disambiguation |
| `event_name` | VARCHAR | From dim (e.g., Transfer, Swap) |
| `event_category` | VARCHAR | From dim (token_transfer, approval, swap, other) |
| `event_type` | VARCHAR | From dim (erc20_transfer, nonstandard_mint, etc.) |
| `pre_enrichment_hash` | VARCHAR | Required by existing_decoded CTE on incremental runs |
| `has_event_data` | BOOLEAN | `data != '0x'` — token_transfers filter (raw `data` column dropped) |
| `decoded_log` | VARIANT | UDF/override output |
| `decoded_log_status` | BOOLEAN | Decode success flag |
| `source_row_hash` | VARCHAR | Final hash (pre_enrichment + decoded output) |
| `processed_at` | TIMESTAMP_NTZ | Processing timestamp |
| `dbt_invocation_id` | VARCHAR | dbt run ID |

**Dropped from output (available via JOIN):**

| Column | Available from | Reason |
|--------|---------------|--------|
| `topics` (ARRAY) | `fact_evm_events` | Raw indexed topics — large, rarely needed downstream |
| `topic_data` | `fact_evm_events` | Redundant with decoded_log |
| `data` (VARCHAR) | `fact_evm_events` | Raw event data — large, replaced by decoded_log |
| `event_info` (VARIANT) | `gold_events_metadata` | Full ABI JSON — very large, used only by UDF |
| ~~`pre_enrichment_hash`~~ | **KEPT** | Required by existing_decoded CTE — dropping would break incremental runs |

## Config-Driven Chain Enablement

**Macro:** `decoded_events_enabled_chains()` in `macros/config/evm_chains_config.sql`

```python
{% macro decoded_events_enabled_chains() %}
  {{ return(['ink']) }}
{% endmacro %}
```

**How it works:**
- Config defines the universe of enabled chains (currently: ink only)
- `only_run_chains` runtime var overrides for specific runs
- If neither is set, config chains are used as default
- To add a chain: append to the list and run

**Interaction:**

| Config | `--vars` | Effective chains |
|--------|----------|-----------------|
| `['ink']` | (none) | ink |
| `['ink']` | `{"only_run_chains": ["ethereum"]}` | ethereum (runtime override) |
| `['ink', 'ethereum', 'base']` | (none) | ink, ethereum, base |
| `['ink', 'ethereum', 'base']` | `{"only_run_chains": ["ethereum"]}` | ethereum |

## How delete+insert Works

From `dbt-core/macros/materializations/models/incremental/merge.sql:59-89`:

```sql
DELETE FROM target WHERE (unique_key_cols) IN (
    SELECT DISTINCT unique_key_cols FROM staging
) AND <incremental_predicates>;

INSERT INTO target (cols) SELECT cols FROM staging;
```

- DELETE scoped by BOTH unique_key match AND predicates
- INSERT is unconditional
- Predicates protect historical partitions outside the predicate window

### Scenario Behavior

| Scenario | CTE filter | DELETE | INSERT | Result |
|----------|-----------|-------|--------|--------|
| Lookback dates | `block_date >= 3d` | Full partition delete (pred allows) | Full partition replace | ✓ |
| New chain | `chain IN (new)` | No-op (zero rows in target) | Additive insert | ✓ |
| New topic_0 (historical) | `topic_0 IN (new)` | Only rows with that topic_0 deleted (pred restricts) | Adds re-decoded rows | ✓ |
| Forced backfill chain | `chain IN (backfill)` | Full chain delete (pred allows) | Full reprocessing | ✓ |

## End-to-End Verification (2026-03-17)

Comprehensive system analysis confirmed the following:

### Override Data Flow — VERIFIED
- `has_override`, `override_event_type`, `override_decoded_log` columns do NOT exist in any Gold model
- Override data lives in `additional_chain_metadata:decoded_event_data` for: **Tron** (TRC-20/TRC-10 via SonarX), **Optimism** (genesis token transfers on full refresh), **Tempo** (TIP-20 transfers)
- The inline VARIANT check `additional_chain_metadata:decoded_event_data IS NOT NULL` is correct

### Downstream Consumers — VERIFIED
- `fact_evm_decoded_events` has ONE downstream consumer: `fact_evm_token_transfers`
- Token transfers does NOT use any dropped columns (topics, topic_data, data, event_info)
- `gold_events_metadata` is consumed only by decoded_events (inner join) and the CTE filter macro (compile-time detection)
- `int_metadata_recency` is consumed only by decoded_events (compile-time) and the CTE filter macro

### No Boolean Flag Consumers — VERIFIED
- `is_token_transfer`, `is_approval`, `is_swap` were computed in Gold view, NOT persisted in Silver/Bronze
- No model outside the events_metadata pipeline references these booleans
- Safe to replace with `event_category`/`event_type`

### Schema Change Safety — CRITICAL FINDING RESOLVED
- `pre_enrichment_hash` MUST remain in the output — the `existing_decoded` CTE reads it from `{{ this }}` on every incremental run
- Dropping it would cause `SQL compilation error: 'PRE_ENRICHMENT_HASH' does not exist` on the first incremental run
- **Resolution:** Kept in output (32-char MD5 hash, negligible storage)

### Infrastructure — VERIFIED
- `NEXTGEN_EVM_LARGE` and `NEXTGEN_EVM_2XL` warehouse names are valid (used by fact_evm_events, etc.)
- `decoded_events_enabled_chains()` macro does NOT affect `build_evm_union_all_sql` (separate function, not iterated)
- `dynamic_warehouse_prehook` logic: test_mode → small WH, full_refresh → large WH, else → small WH

---

## Testing Plan

### Prerequisites

```bash
cd ~/dbt/nextgen_dbt && source syncenv
```

**Dependency chain that must be run first:**
```
raw_events_metadata → bronze_events_metadata → silver_events_metadata → gold_events_metadata
                                                                              ↓
                                              int_metadata_recency    fact_evm_decoded_events
```

### Phase 1: Compile Verification (DONE)

All models compile cleanly. Verified:
- delete+insert strategy with partition-level unique_key
- Ink chain filter applied via `decoded_events_enabled_chains()`
- Override columns from `additional_chain_metadata` (not top-level)
- `event_category`/`event_type` in dim pipeline (Bronze through Gold)
- No boolean flags in Gold
- Chain-level rows in `int_metadata_recency`

### Phase 2: Dimension Pipeline

**Run the events_metadata SCD2 pipeline to populate event_category/event_type:**
```bash
# Bronze: adds event_category/event_type classification
dbt run -s bronze_events_metadata

# Silver: includes new columns in attribute_hash → new SCD2 versions
dbt run -s silver_events_metadata

# Gold: view passes through new columns
dbt run -s gold_events_metadata
```

**Verify classification:**
```sql
SELECT event_category, event_type, COUNT(*) as cnt
FROM GOLD.EVENTS_METADATA.events
WHERE is_current = TRUE
GROUP BY 1, 2
ORDER BY cnt DESC
LIMIT 20;
```

Expected: Transfer → (token_transfer, erc20_transfer), Approval → (approval, single_approval), etc.

**Verify SCD2 propagation:**
```sql
-- New SCD2 versions should exist with event_category/event_type in attribute_hash
SELECT artemis_event_id, event_name, event_category, event_type,
       effective_start_ts, is_current, attribute_hash
FROM GOLD.EVENTS_METADATA.events
WHERE event_name = 'Transfer'
ORDER BY effective_start_ts DESC
LIMIT 10;
```

### Phase 3: Metadata Recency

**Seed chain-level recency rows:**
```bash
dbt run -s int_metadata_recency
```

**Verify chain rows exist:**
```sql
SELECT dimension_name, consumer_model, artemis_chain_id, chain,
       synced_through_ts, last_synced_at
FROM CORE.REGISTRIES.metadata_recency
ORDER BY artemis_chain_id
LIMIT 30;
```

Expected: One row per active chain, all with `synced_through_ts = 1970-01-01`.

### Phase 4: Decoded Events — Ink Test

**4a. Full refresh (first run creates the table):**
```bash
dbt run -s fact_evm_decoded_events --full-refresh
```

This runs with `NEXTGEN_EVM_2XL` warehouse. Ink only (config default). Creates `GOLD.EVM.decoded_events`.

**4b. Verify output schema:**
```sql
SELECT column_name, data_type
FROM GOLD.INFORMATION_SCHEMA.COLUMNS
WHERE table_schema = 'EVM' AND table_name = 'DECODED_EVENTS'
ORDER BY ordinal_position
LIMIT 30;
```

Expected: 24 columns (see Output Schema section). NO topics, topic_data, data, event_info.

**4c. Verify row counts:**
```sql
SELECT artemis_chain_id, block_date, COUNT(*) as cnt
FROM GOLD.EVM.decoded_events
WHERE block_date >= CURRENT_DATE - 3
GROUP BY 1, 2
ORDER BY 2 DESC
LIMIT 30;
```

Expected: Only ink chain rows. ~3 days of data.

**4d. Verify decoded_log quality:**
```sql
-- Check decode success rate
SELECT decoded_log_status, COUNT(*) as cnt,
       ROUND(COUNT(*) * 100.0 / SUM(COUNT(*)) OVER(), 2) as pct
FROM GOLD.EVM.decoded_events
WHERE artemis_chain_id = 'ink'
GROUP BY 1
LIMIT 10;

-- Sample decoded logs
SELECT event_name, event_category, event_type,
       decoded_log, decoded_log_status
FROM GOLD.EVM.decoded_events
WHERE artemis_chain_id = 'ink'
  AND block_date >= CURRENT_DATE - 1
LIMIT 10;
```

**4e. Verify hash chain link:**
```sql
-- Confirm upstream_source_row_hash matches fact_evm_events
SELECT de.transaction_hash, de.event_index,
       de.upstream_source_row_hash = fe.source_row_hash as hash_matches
FROM GOLD.EVM.decoded_events de
JOIN GOLD.EVM.fact_events fe
    ON de.transaction_hash = fe.transaction_hash
    AND de.event_index = fe.event_index
    AND de.artemis_chain_id = fe.artemis_chain_id
WHERE de.artemis_chain_id = 'ink'
  AND de.block_date >= CURRENT_DATE - 1
LIMIT 100;
```

Expected: All rows show `hash_matches = TRUE`.

**4f. Verify chain-level recency update:**
```sql
SELECT artemis_chain_id, synced_through_ts, last_synced_at
FROM CORE.REGISTRIES.metadata_recency
WHERE dimension_name = 'events_metadata'
  AND consumer_model = 'decoded_events'
ORDER BY last_synced_at DESC
LIMIT 5;
```

Expected: Ink row has updated `synced_through_ts` and `last_synced_at`. All other chains still at epoch.

### Phase 5: Incremental Run

**5a. Run incremental (hybrid pass-through):**
```bash
dbt run -s fact_evm_decoded_events
```

This uses `NEXTGEN_EVM_LARGE` warehouse. Should process only lookback window (~3 days).

**5b. Verify hybrid pass-through efficiency:**

Check dbt logs for:
- "DECODED EVENTS: Model-Level Detection" — should show "None detected" if no new events since Phase 4
- "Compile-Time Detection" — should show "New chains: None detected"

The run should be fast because most rows are pass-through (no UDF call).

**5c. Row count stability check:**
```sql
-- Row counts should be stable (no duplicates)
SELECT artemis_chain_id, block_date, COUNT(*) as cnt
FROM GOLD.EVM.decoded_events
WHERE block_date >= CURRENT_DATE - 3
GROUP BY 1, 2
ORDER BY 2 DESC
LIMIT 30;
```

Compare with Phase 4c results — counts should match (±new events since last run).

### Phase 6: Override Verification (Tron/Optimism)

**Only needed when those chains are enabled.** Ink has no override events, so this phase is deferred.

When testing Tron:
```sql
-- Verify override events are decoded via VARIANT, not UDF
SELECT
    additional_chain_metadata:decoded_event_data IS NOT NULL as has_override,
    decoded_log_status,
    COUNT(*) as cnt
FROM GOLD.EVM.decoded_events
WHERE artemis_chain_id = 'tron'
GROUP BY 1, 2
LIMIT 10;
```

### Phase 7: Token Transfers (Future)

1. Set `enabled=true` in `fact_evm_token_transfers.sql`
2. Run: `dbt run -s fact_evm_token_transfers`
3. Verify config-driven extraction:
```sql
SELECT event_type, transfer_category, COUNT(*) as cnt
FROM GOLD.EVM.token_transfers
WHERE artemis_chain_id = 'ink'
GROUP BY 1, 2
ORDER BY cnt DESC
LIMIT 20;
```

---

## Design Decisions

| Decision | Rationale |
|----------|-----------|
| delete+insert over MERGE | MERGE does row-level matching (168.5B rows). delete+insert operates on partition-level keys — near-instant partition pruning |
| Hybrid pass-through | delete+insert requires emitting ALL rows per partition. Pass-through avoids re-invoking expensive UDF on unchanged rows |
| Model-level detection | Detected topic_0s must appear in BOTH CTE filter and pred filter. Only way to pass to pred filter (in config block) is detection before config |
| Chain-level recency | Global watermark would hide unprocessed events for other chains during `only_run_chains` runs |
| event_category/event_type at Bronze | Changes feed SCD2 → effective_start_ts → metadata_recency → decoded_events re-processing. Full pipeline propagation for classification changes |
| pre_enrichment_hash in output | Required by `existing_decoded` CTE on incremental runs. Dropping would break incremental mode |
| upstream_source_row_hash in output | Hash chain link to `fact_evm_events.source_row_hash` for upstream traceability |
| Config-driven extraction | Adding new token transfer event types requires only macro config changes, no SQL edits |
| decoded_events_enabled_chains | Persistent config for which chains are enabled. Separate from `only_run_chains` (runtime override) |

## Open Items

1. ~~**Output schema trimming**~~ — DONE
2. ~~**Config-driven chain enablement**~~ — DONE
3. ~~**Override verification**~~ — VERIFIED via E2E analysis (Tron, Optimism, Tempo use `additional_chain_metadata:decoded_event_data`)
4. ~~**Downstream views**~~ — DONE. Views now derive `is_mint`/`is_burn` from `transfer_category` for backward compatibility
5. ~~**dbt tests**~~ — DONE. schema.yml added for decoded_events (not_null on key columns + uniqueness)
6. ~~**Table location**~~ — Confirmed `GOLD.EVM` (model config `database="GOLD", schema="EVM"`)
