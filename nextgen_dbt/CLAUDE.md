# NextGen DBT — CLAUDE.md

Guidance specific to the `nextgen_dbt/` project. Additive to the root `~/dbt/CLAUDE.md`.

## Working Directory

All dbt commands for nextgen must run from `~/dbt/nextgen_dbt/`:

```bash
cd ~/dbt/nextgen_dbt && source syncenv && dbt compile -s <model>
```

## Architecture Overview

```
Gold per-chain models (gold_ethereum_events, gold_ink_events, ...)
    ↓ UNION ALL via evm_chains_config()
fact_evm_events (unified)
    ↓ INNER JOIN gold_events_metadata (ABI registry)
fact_evm_decoded_events (decode UDF, delete+insert)
    ↓ INNER JOIN gold_events_metadata WHERE event_category = 'token_transfer'
fact_evm_token_transfers (extraction + pricing, delete+insert)
    ↓ LEFT JOIN gold_address_labels
vw_evm_token_transfers_labeled / vw_evm_token_transfers_asof (views)
```

### Key Design Principles

- **Dimensions are decoupled from materialization.** Base tables don't store dim classifications. Views re-join to dims for current/point-in-time truth.
- **Pricing is materialized** on token_transfers (most-queried column, hash chain makes it self-correcting).
- **Labels are NOT materialized** — resolved at query time via views (volatile, always fresh).
- **Detection is self-healing** — new/changed dim entries are automatically detected and backfilled.

## Chain Configuration

Two levels of chain control:

| Control | Scope | Where |
|---------|-------|-------|
| `evm_chains_config()` | Which chains are in unified `fact_evm_*` tables | `macros/config/evm_chains_config.sql` |
| `token_transfers_enabled_chains()` | Which chains token_transfers processes | `macros/config/evm_chains_config.sql` |
| `only_run_chains` var | Runtime restriction for any model | `--vars '{"only_run_chains": ["tempo"]}'` |

**decoded_events** processes ALL chains in `fact_evm_events` by default. Use `only_run_chains` to restrict.

**token_transfers** defaults to `token_transfers_enabled_chains()`. Use `only_run_chains` to override.

**Rollout order:** Enable in `evm_chains_config()` first → validate Gold models → run decoded_events (with `only_run_chains` for new chain) → validate → enable in `token_transfers_enabled_chains()`.

## Detection System

Both `decoded_events` and `token_transfers` have self-healing detection that automatically identifies and backfills new/changed dimension entries.

### How It Works

1. **Metadata recency tracking** (`CORE.REGISTRY.metadata_recency`): Each consumer model has per-chain watermarks (`synced_through_ts`) tracking the latest dim `effective_start_ts` it has processed.

2. **Model-level detection** (execute block, before config): Queries `MIN(synced_through_ts)` across processing chains, then detects dim entries with `effective_start_ts > synced_through`.

3. **Detection bridge**: Detected topics + manual `fully_backfill_events` are materialized into a session temp table via `create_detected_events_bridge()`. This table is the single source of truth for "which events need historical backfill."

4. **CTE + pred filter alignment**: Both filters reference the bridge table via SQL subquery: `OR (topic_0, itc) IN (SELECT ... FROM _de_detected_events)`. One table, two consumers, zero drift. The bridge exists because `config()` is a no-op at run time — pred filter SQL is locked at parse time when detected events are `[]`. The subquery is evaluated by Snowflake at DELETE time, when the temp table exists.

5. **Post-hook watermark update**: After successful run, `update_metadata_recency` advances `synced_through_ts` to the current global `MAX(effective_start_ts)`.

### Detection Scope Difference

| Model | Detects | Query |
|-------|---------|-------|
| decoded_events | ALL new/changed events | `WHERE is_current AND effective_start_ts > synced_through` |
| token_transfers | Only token_transfer events | Same + `AND event_category = 'token_transfer'` |

### New Chain Handling

New chains (epoch watermark) are handled separately:
- **Event detection skipped** for epoch chains (would detect ALL events, hitting Snowflake's 200K IN clause limit)
- **New-chain detection** (CTE filter's `detect_new_chains=true`) compares source vs target chains via target inspection
- The `only_run_chains` AND clause ensures only enabled chains are processed

### Dim Rebuild Protection

If the events metadata dim is full-refreshed, ALL rows get a fresh `effective_start_ts`. Without protection, detection would try to backfill the entire dim (300K+ topics in an IN clause).

**Ratio-based detection:** Before fetching topic_0s, the system checks `detected_count / total_dim_count`. If > 50%, it's a rebuild — detection is skipped and the run proceeds with lookback-only. The post-hook advances watermarks past the rebuild timestamp, restoring steady state on the next run.

**Recovery after dim rebuild:**
1. First run after rebuild: detection skipped (rebuild detected), lookback-only, watermarks advance
2. Next run: watermarks current, detection sees 0 new events, steady state

### Materialization Boundary

Base tables do NOT store dim classifications. Only extraction artifacts are materialized:

| Model | Dim Columns on Base Table | NOT on Base Table (view-resolved) |
|-------|--------------------------|-----------------------------------|
| fact_evm_decoded_events | (none — pure decode artifact) | event_name, event_type, event_category, event_subtype |
| fact_evm_token_transfers | event_name, event_subtype (→ transfer_category) | event_type, event_category |

**Decision rule:** Before triggering a backfill for a dim change, check if ANY output column on the base table would change. If only view-resolved columns changed, skip the backfill — views already reflect the update.

Detection uses inline `tt_output_hash` (MD5 of `event_name + event_subtype`) to automatically suppress false-positive detections where only non-output columns changed (e.g., `event_type` renames).

### Known Edge Cases

1. **Event reclassified AWAY from token_transfer**: Orphan detection automatically finds events whose previous SCD2 version was `token_transfer` but current version is not, and adds their `topic_0` to the backfill list for cleanup.
2. **token_transfers runs before decoded_events for new events**: Historical data for new events missed if decoded_events hasn't decoded them yet. Dagster must enforce ordering.
3. **Old watermark drag**: One stale chain's watermark can drag `MIN()` down, causing over-detection. Performance impact only, not correctness.
4. **`effective_start_ts` must be monotonically increasing**: SCD2 dims must never backdate this field, or detection will miss entries.
5. **Dim full refresh**: Handled by ratio-based rebuild detection (>50% of dim changed = rebuild). See above.

## Incremental Variables

All passed via `--vars '{...}'`:

| Variable | Default | Effect |
|----------|---------|--------|
| `only_run_chains` | `[]` (use config macro) | Restrict to specific chains |
| `fully_backfill_chains` | `[]` | Force full reprocessing for named chains |
| `fully_backfill_events` | `[]` | Force full reprocessing for specific (topic_zero, itc) pairs: `[{"topic_zero": "0x...", "itc": 2}]` |
| `lookback_days` | `3` | Override incremental lookback window |
| `allow_full_refresh_evm_decoded_events` | `false` | Must be `true` to allow `--full-refresh` on decoded_events |
| `allow_full_refresh_evm_token_transfers` | `false` | Must be `true` to allow `--full-refresh` on token_transfers |
| `override_warehouse` | none | Override Snowflake warehouse for the run |

## Full Refresh Protection

Models tagged `protect_from_full_refresh` will NOT full-refresh unless the model-specific var is set to `true`:
- `allow_full_refresh_evm_decoded_events` for decoded_events
- `allow_full_refresh_evm_token_transfers` for token_transfers

If someone passes `--full-refresh` without the var, the model runs as a normal 3-day incremental instead of dropping and recreating.

## Common Operations

### Enable a New Chain for Decoded Events

1. Ensure chain is already in `evm_chains_config()` with `enabled_facts` including `'events'`
2. Run `int_metadata_recency` to create recency rows: `dbt run -s int_metadata_recency --target prod`
3. Run decoded_events with `only_run_chains` to limit blast radius:
   ```bash
   dbt run -s fact_evm_decoded_events --target prod --vars '{"only_run_chains": ["<chain>"], "override_warehouse": "NEXTGEN_EVM_2XL"}'
   ```
4. Validate: `/validate-decoded-events-for-chain <chain>`
5. Verify watermark updated: `SELECT * FROM CORE.REGISTRY.metadata_recency WHERE consumer_model = 'decoded_events' AND chain = '<chain>'`

### Enable a Chain for Token Transfers

Prerequisites: chain must already be validated in decoded_events.

1. Add chain name to `token_transfers_enabled_chains()` in `macros/config/evm_chains_config.sql`
2. Run token_transfers with `only_run_chains`
3. Verify watermark updated for `consumer_model = 'token_transfers'`

### Check Detection Health

```sql
-- Watermark status for all consumers
SELECT consumer_model, chain, synced_through_ts, last_synced_at
FROM CORE.REGISTRY.METADATA_RECENCY
WHERE dimension_name = 'events_metadata'
ORDER BY consumer_model, chain;
```

### Force Backfill Specific Events

```bash
dbt run -s fact_evm_decoded_events --vars '{"fully_backfill_events": [{"topic_zero": "0xddf252ad...", "itc": 2}]}'
```

### Force Backfill Specific Chains

```bash
dbt run -s fact_evm_decoded_events --vars '{"fully_backfill_chains": ["ethereum"]}'
```

## Long-Running Prod Runs

Snowflake external browser auth sessions can timeout during multi-hour runs. For runs expected to take >1 hour:

- **Re-authenticate immediately before starting**: `snowsql -c artemis -q "SELECT 1;"`
- **Consider splitting into smaller batches** via `only_run_chains` (2-3 chains per run)
- The staging table creation (`CreateTableAsSelect`) is the expensive step; if auth expires between staging and DELETE+INSERT, the run fails silently with no data change
- **Safe to retry**: failed runs leave the target table and watermarks untouched

## File Locations

| What | Where |
|------|-------|
| Chain config + enabled chains | `macros/config/evm_chains_config.sql` |
| Gold column definitions | `macros/config/gold_schema.sql` |
| Decoded events model | `models/core/evm/fact_evm_decoded_events.sql` |
| Token transfers model | `models/core/evm/fact_evm_token_transfers.sql` |
| Token transfer extraction rules | `macros/sql_operations/build_token_transfer_extraction.sql` |
| Metadata recency registry | `models/registries/int_metadata_recency.sql` |
| CTE filter macro | `macros/incremental/build_chain_event_date_cte_filter.sql` |
| Pred filter macro | `macros/incremental/build_chain_event_date_pred_filter.sql` |
| Recency post-hook macro | `macros/registries/update_metadata_recency.sql` |
| Validation reports | `documentation/migration_validation_reports/` |
