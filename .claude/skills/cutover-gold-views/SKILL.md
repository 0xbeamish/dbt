---
name: cutover-gold-views
description: Use when ready to switch a chain's UNION ALL from materialized Gold tables to views — replaces Gold table models with view versions, removes shadow VW models, and collects DROP TABLE SQL for storage reclamation
argument-hint: "<chain_name> (e.g., ethereum, arbitrum, linea)"
---

# Cutover Gold Views

Replace materialized Gold table models with their view equivalents and clean up shadow `_vw` models. This is the final step after shadow views have been validated.

**Run this ONLY after:**
- Shadow `_vw` models deployed and validated (via `/validate-gold-view-migration <chain>`)
- Parent table clustering converged (`average_depth < 5`)
- Validation report generated with PASS status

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

For each Gold model's schema.yml entry:

**Update config** — remove incremental-specific keys, set view materialization:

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

**Strip all tests** from Gold entries — `columns:` tests, `data_tests:`, everything. Views would full-scan the underlying table on every test run, which is expensive and redundant. Tests belong on the materialized parent (Bronze or Silver).

After stripping, verify parent models already have equivalent test coverage. Flag any gaps but don't auto-migrate — the parent schema.yml should be reviewed manually.

## Step 4: Delete Shadow VW Models

Remove the shadow `_vw` files — they're no longer needed since the main Gold models are now views:

```bash
rm nextgen_dbt/models/chains/evm/<chain>/*/gold/gold_<chain>_*_vw.sql
```

**Orphan VW views in Snowflake:** The `_vw` views (`GOLD.<CHAIN>.FACT_EVENTS_VW`, etc.) will persist in Snowflake after the files are deleted — dbt no longer manages them. Add DROP VIEW statements to the production SQL drop file alongside the DROP TABLE statements:

```sql
-- Clean up orphan shadow views
DROP VIEW IF EXISTS GOLD.<CHAIN_UPPER>.FACT_EVENTS_VW;
DROP VIEW IF EXISTS GOLD.<CHAIN_UPPER>.FACT_BLOCKS_VW;
DROP VIEW IF EXISTS GOLD.<CHAIN_UPPER>.FACT_TRANSACTIONS_VW;
DROP VIEW IF EXISTS GOLD.<CHAIN_UPPER>.FACT_TRACES_VW;
```

## Step 5: Append DROP TABLE SQL

Write to a **per-chain file**: `nextgen_dbt/documentation/gold_view_migration/cleanup/<chain>_cleanup.sql`.

Create the `cleanup/` directory if it doesn't exist. Per-chain files avoid merge conflicts when multiple chains are cut over concurrently.

File content:

```sql

-- <CHAIN_UPPER>
DROP TABLE IF EXISTS GOLD.<CHAIN_UPPER>.FACT_EVENTS;
DROP TABLE IF EXISTS GOLD.<CHAIN_UPPER>.FACT_BLOCKS;
DROP TABLE IF EXISTS GOLD.<CHAIN_UPPER>.FACT_TRANSACTIONS;
DROP TABLE IF EXISTS GOLD.<CHAIN_UPPER>.FACT_TRACES;
```

Only include fact types that exist for the chain (check `evm_chains_config()` `available_facts`).

## Step 6: Compile and Verify

```bash
cd ~/dbt/nextgen_dbt && source syncenv
dbt compile -s gold_<chain>_events gold_<chain>_blocks gold_<chain>_transactions gold_<chain>_traces
```

Verify:
1. Gold models compile as `CREATE VIEW` statements
2. **No `_vw` models remain** in compiled output
3. Compile the unified model to confirm UNION ALL resolves: `dbt compile -s fact_evm_events`
4. The UNION ALL branch for this chain references the same model name as before

## Dagster Pipeline Note

After cutover, Gold models are views — they no longer need incremental runs. Dagster jobs that trigger `dbt run` on Gold per-chain models will still work (dbt refreshes the view definition, which is a no-op), but the compute is wasted. Consider removing cut-over chains from Gold-layer Dagster jobs, or note that the runs will be trivially fast (~0s per view).

The parent Bronze/Silver models still need their regular incremental runs — those are unchanged.

## Common Mistakes

| Mistake | Fix |
|---------|-----|
| Changing the alias to include `_vw` | Alias must stay `fact_<type>` (no suffix) so the Snowflake object name is unchanged |
| Forgetting to delete `_vw` shadow models | They'll cause duplicate views in Snowflake if left behind |
| Leaving tests on Gold view entries | Views full-scan underlying table — strip all tests, verify parent has coverage |
| Running DROP TABLE before dbt deploy | dbt needs the table to exist so it can drop it during view creation |
| Modifying `evm_chains_config` model_ref | Not needed — the filename didn't change, so the ref resolves the same way |
