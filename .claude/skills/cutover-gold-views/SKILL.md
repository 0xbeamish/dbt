---
name: cutover-gold-views
description: Use when ready to switch a chain's UNION ALL from materialized Gold tables to views — replaces Gold table models with view versions, removes shadow VW models, and collects DROP TABLE SQL for storage reclamation
argument-hint: "<chain_name> (e.g., ethereum, arbitrum, linea)"
---

# Cutover Gold Views

Replace materialized Gold table models with their view equivalents and clean up shadow `_vw` models. This is the final step after shadow views have been validated.

**Run this ONLY after:**
- Shadow `_vw` models deployed and validated (via `/convert-gold-to-views`)
- Parent table clustering converged (`average_depth < 5`)
- Queries against VW models confirmed equivalent to table queries

## How the UNION ALL References Work

The `build_evm_union_all_sql` macro constructs model names from `evm_chains_config()`:

```
model_ref ~ "_" ~ fact_type
```

Example: `model_ref: 'gold_ethereum'` → `gold_ethereum_events`, `gold_ethereum_blocks`, etc.

**Key insight:** The macro doesn't care whether the referenced model is a table or a view. If `gold_ethereum_events.sql` changes from incremental to view materialization, the `ref()` resolves the same way. **No changes to `evm_chains_config` are needed.**

## Step 1: Discover Models to Cut Over

For the chain, identify:

```bash
# Shadow VW models (source of truth for view SQL)
ls nextgen_dbt/models/chains/evm/<chain>/*/gold/gold_<chain>_*_vw.sql

# Existing Gold table models (to be replaced)
ls nextgen_dbt/models/chains/evm/<chain>/*/gold/gold_<chain>_*.sql | grep -v '_vw'
```

For each pair (`gold_<chain>_<type>.sql` + `gold_<chain>_<type>_vw.sql`), verify the VW model exists before proceeding.

## Step 2: Replace Gold Table Models with View Content

For each Gold model, replace the entire file content with the view version. **Keep the same filename** — this is what makes the UNION ALL work without config changes.

**Before** (`gold_ethereum_events.sql` — incremental table):
```sql
{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_events",
    materialized="incremental",
    unique_key="block_date",
    incremental_strategy="delete+insert",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    cluster_by=["block_date"],
    snowflake_warehouse='NEXTGEN_ETHEREUM_SMALL',
    pre_hook=[dynamic_warehouse_prehook(...)],
    full_refresh=var("allow_full_refresh_chains", false),
    database="GOLD",
    schema="ETHEREUM",
    group="ethereum"
) }}

select
    {{ gold_columns('evm', 'events') }}
from {{ ref("bronze_ethereum_events") }}
where {{ build_date_cte_filter(...) }}
```

**After** (`gold_ethereum_events.sql` — view):
```sql
{{ config(
    alias="fact_events",
    materialized="view",
    database="GOLD",
    schema="ETHEREUM",
    group="ethereum"
) }}

select
    {{ gold_columns('evm', 'events') }}
from {{ ref("bronze_ethereum_events") }}
```

Changes:
- Remove `{% set lookback_days %}` line
- `materialized` → `"view"`
- Remove: `unique_key`, `incremental_strategy`, `incremental_predicates`, `cluster_by`, `snowflake_warehouse`, `pre_hook`, `full_refresh`
- Keep: `alias` (same as before — NO `_vw` suffix), `database`, `schema`, `group`
- Remove `where` clause
- Remove incremental comments
- For Silver-backed chains: flatten any CTE, select directly from `ref()`

**The alias stays `fact_events` (not `fact_events_vw`).** When dbt detects the existing `GOLD.ETHEREUM.FACT_EVENTS` is a TABLE but the model wants a VIEW, it will DROP the table and CREATE the view automatically.

## Step 3: Update schema.yml

For each Gold model's schema.yml entry, update the config to reflect view materialization:

**Remove** from config:
- `unique_key`
- `incremental_strategy`
- `incremental_predicates`
- `merge_exclude_columns`
- `cluster_by`
- `snowflake_warehouse`
- `pre_hook`
- `full_refresh`

**Update**:
- `materialized: view`

**Update description** to reflect the model is now a view:
```yaml
  - name: gold_<chain>_<type>
    description: "Gold layer view for <chain> <type> — production-grade column projection from <parent_layer>"
    config:
      materialized: view
      database: GOLD
      schema: <CHAIN_UPPER>
```

## Step 4: Migrate Tests from Gold to Upstream Parent

Views don't need their own data tests — the underlying table is the source of truth. Move tests from the Gold model's schema.yml to the parent (Bronze or Silver) model's schema.yml.

### Process

1. Read the Gold model's schema.yml entry. Identify all tests (under `columns:` or `data_tests:`).
2. Read the parent model's schema.yml entry. Check which tests already exist there.
3. **Copy missing tests** from Gold to parent. Adjust column names if Bronze/Silver uses different names (e.g., `tx_hash` in Bronze vs `transaction_hash` in Gold — but after `gold_columns` projection, names should match).
4. **Remove tests** from the Gold model's schema.yml entry (the view version doesn't need them).
5. Verify test parity: `dbt test --select <parent_model>` should pass with the migrated tests.

### What to Migrate

| Test Type | Action |
|-----------|--------|
| `unique` / `not_null` on columns | Move to parent — these validate source data integrity |
| `unique_combination_of_columns` | Move to parent — validates grain at the source |
| `accepted_values` | Move to parent — validates data quality at source |
| `relationships` (foreign key) | Move to parent — validates referential integrity |
| `legacy_comparison` tagged tests | **Remove** — these compare Gold table to legacy; not applicable to views |

### Example

**Before** (Gold schema.yml):
```yaml
  - name: gold_ethereum_events
    columns:
      - name: transaction_hash
        tests:
          - not_null
      - name: block_date
        tests:
          - not_null
    data_tests:
      - dbt_utils.unique_combination_of_columns:
          combination_of_columns: [transaction_hash, event_index]
```

**After** (parent Bronze schema.yml gets the tests, Gold entry stripped):
```yaml
  # In bronze schema.yml — tests added here
  - name: bronze_ethereum_events
    columns:
      - name: transaction_hash
        tests:
          - not_null
      - name: block_date
        tests:
          - not_null
    data_tests:
      - dbt_utils.unique_combination_of_columns:
          combination_of_columns: [transaction_hash, event_index]
```

## Step 5: Delete Shadow VW Models

Remove the shadow `_vw` files — they're no longer needed since the main Gold models are now views:

```bash
rm nextgen_dbt/models/chains/evm/<chain>/*/gold/gold_<chain>_*_vw.sql
```

Also remove their schema.yml entries (added by `/convert-gold-to-views`).

## Step 6: Append DROP TABLE SQL

Append to `nextgen_dbt/documentation/gold_view_migration/production_sql_drop_tables.sql`.

If the file doesn't exist yet, create it with this header:

```sql
-- ============================================================
-- GOLD VIEW MIGRATION: Drop Old Gold Tables
-- ============================================================
-- Run AFTER cutover PR is merged and dbt has deployed views.
--
-- dbt should handle the materialization switch (DROP TABLE + CREATE VIEW)
-- automatically when it detects the model changed from incremental to view.
-- These statements are provided as FALLBACK to reclaim storage if tables
-- persist after dbt deploy.
--
-- ONLY run after confirming views are live and working.
-- ============================================================
```

Append per-chain:

```sql

-- <CHAIN_UPPER>
DROP TABLE IF EXISTS GOLD.<CHAIN_UPPER>.FACT_EVENTS;
DROP TABLE IF EXISTS GOLD.<CHAIN_UPPER>.FACT_BLOCKS;
DROP TABLE IF EXISTS GOLD.<CHAIN_UPPER>.FACT_TRANSACTIONS;
DROP TABLE IF EXISTS GOLD.<CHAIN_UPPER>.FACT_TRACES;
```

Only include fact types that exist for the chain (check `evm_chains_config()` `available_facts`).

## Step 7: Compile and Verify

```bash
cd ~/dbt/nextgen_dbt && source syncenv
dbt compile -s gold_<chain>_events gold_<chain>_blocks gold_<chain>_transactions gold_<chain>_traces
```

Verify:
1. Gold models compile as `CREATE VIEW` statements
2. **No `_vw` models remain** in compiled output
3. Compile the unified model to confirm UNION ALL resolves: `dbt compile -s fact_evm_events`
4. The UNION ALL branch for this chain references the same model name as before

## Common Mistakes

| Mistake | Fix |
|---------|-----|
| Changing the alias to include `_vw` | Alias must stay `fact_<type>` (no suffix) so the Snowflake object name is unchanged |
| Forgetting to delete `_vw` shadow models | They'll cause duplicate views in Snowflake if left behind |
| Not removing `_vw` entries from schema.yml | Orphan schema entries cause dbt warnings |
| Running DROP TABLE before dbt deploy | dbt needs the table to exist so it can drop it during view creation |
| Modifying `evm_chains_config` model_ref | Not needed — the filename didn't change, so the ref resolves the same way |
