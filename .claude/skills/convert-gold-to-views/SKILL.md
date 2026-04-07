---
name: convert-gold-to-views
description: Use when converting a nextgen EVM chain's Gold models to shadow VW_ views — creates parallel view models alongside existing tables, adds clustering post-hook to parent Bronze/Silver models, and collects production SQL for clustering registration
argument-hint: "<chain_name> (e.g., ethereum, arbitrum, linea)"
---

# Convert Gold Models to Shadow Views

Create parallel `_vw` view models alongside existing Gold incremental tables. The existing tables remain untouched — views coexist for a validation period before switching.

**Proof of concept:** `nextgen_dbt/documentation/gold_view_migration_proof.md`

**Prerequisites:**
- All Gold models for the chain must use `delete+insert` strategy (not `merge`)
- No `build_hash_based_filter` references in Gold models
- If either condition is not met, run `/migrate-chain-to-delete-insert <chain>` first

## Step 1: Discover Gold Models

Find all Gold models for the chain:

```bash
ls nextgen_dbt/models/chains/evm/<chain>/*/gold/gold_<chain>_*.sql
```

For each model, classify by upstream source. Read the model and check the `ref()`:

- **Bronze-direct**: `from {{ ref("bronze_<chain>_<type>") }}` — parent is Bronze
- **Silver-backed**: `from {{ ref("silver_<chain>_<type>") }}` or CTE reading from Silver — parent is Silver
- **Disabled** (`enabled=false`): Skip entirely
- **Already a view** (`materialized="view"`): Skip — already converted

Record each model's:
- Fact type (events, blocks, transactions, traces)
- Parent model name and layer (bronze or silver)
- Parent model's database config (BRONZE or SILVER)
- Chain schema name (uppercase, e.g., ETHEREUM)

## Step 2: Create VW_ Shadow View Models

For each Gold model, create a parallel `_vw` file in the **same directory**.

### Template: Bronze-Direct Chains

For models that read directly from Bronze (no CTE):

```sql
{{ config(
    alias="fact_<type>_vw",
    materialized="view",
    database="GOLD",
    schema="<CHAIN_UPPER>",
    group="<chain>"
) }}

select
    {{ gold_columns('evm', '<type>') }}
from {{ ref("<bronze_parent>") }}
```

### Template: Silver-Backed Chains

For models that read from Silver (often via a CTE in the existing Gold model). Flatten the CTE — views don't need it:

```sql
{{ config(
    alias="fact_<type>_vw",
    materialized="view",
    database="GOLD",
    schema="<CHAIN_UPPER>",
    group="<chain>"
) }}

select
    {{ gold_columns('evm', '<type>') }}
from {{ ref("<silver_parent>") }}
```

### What to Remove (compared to the existing Gold model)

- `{% set lookback_days = get_lookback_days() %}` — not needed (no incremental filtering)
- `unique_key`, `incremental_strategy`, `incremental_predicates` — view config
- `cluster_by` — meaningless for views
- `snowflake_warehouse`, `pre_hook` — views don't consume compute to create
- `full_refresh` — not applicable
- `where {{ build_date_cte_filter(...) }}` — views expose all data; consumers filter
- CTE wrappers (e.g., `with silver_events as (...)`) — select directly from ref
- All incremental-related comments

### What to Keep

- `alias` — with `_vw` suffix (e.g., `fact_events_vw`)
- `database="GOLD"` — same schema location
- `schema="<CHAIN_UPPER>"` — same schema
- `group="<chain>"` — same group
- `{{ gold_columns('evm', '<type>') }}` — identical column projection

### Naming

| Existing Gold Model | New VW Model | Snowflake Object |
|-------------------|--------------|------------------|
| `gold_ethereum_events.sql` | `gold_ethereum_events_vw.sql` | `GOLD.ETHEREUM.FACT_EVENTS_VW` |
| `gold_linea_blocks.sql` | `gold_linea_blocks_vw.sql` | `GOLD.LINEA.FACT_BLOCKS_VW` |

**CRITICAL: Do NOT modify the existing Gold model. The table stays exactly as-is.**

## Step 3: Add Clustering Post-Hook to Parent Models

For each parent model (Bronze or Silver) identified in Step 1, add the `set_clustering_key` post-hook if not already present.

### Check Current State

Read each parent model's config block. Look for:
- `post_hook` — if already has `set_clustering_key`, skip
- `cluster_by` — if present, leave it AND add the post-hook (belt and suspenders)

### Add Post-Hook

Add to the config block:

```
post_hook=["{{ set_clustering_key(['block_date']) }}"],
```

**Macro location:** `nextgen_dbt/macros/snowflake/hooks/set_clustering_key.sql`

**Why post-hook instead of `cluster_by`:** The `cluster_by` config adds `ORDER BY` to CTAS, causing massive memory spillage on full-refresh of large tables (50B+ rows). The post-hook registers clustering via `ALTER TABLE CLUSTER BY` — Snowflake's Automatic Clustering service then maintains it incrementally in the background with no memory pressure.

### Example: Before and After

**Before** (bronze_ethereum_events.sql config):
```jinja
{{ config(
    alias="fact_events",
    materialized="incremental",
    unique_key="block_date",
    incremental_strategy="delete+insert",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    snowflake_warehouse='NEXTGEN_ETHEREUM_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_ETHEREUM_SMALL', 'NEXTGEN_ETHEREUM_XL')],
    full_refresh=var("allow_full_refresh_chains", false),
    database="BRONZE",
    schema="ETHEREUM",
    group="ethereum"
) }}
```

**After:**
```jinja
{{ config(
    alias="fact_events",
    materialized="incremental",
    unique_key="block_date",
    incremental_strategy="delete+insert",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    post_hook=["{{ set_clustering_key(['block_date']) }}"],
    snowflake_warehouse='NEXTGEN_ETHEREUM_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_ETHEREUM_SMALL', 'NEXTGEN_ETHEREUM_XL')],
    full_refresh=var("allow_full_refresh_chains", false),
    database="BRONZE",
    schema="ETHEREUM",
    group="ethereum"
) }}
```

Only the `post_hook` line is added. Everything else is unchanged.

## Step 4: Update schema.yml for VW Models

For each VW model created, add an entry to the chain's gold `schema.yml` file (same directory as the VW model).

Add under the `models:` list:

```yaml
  - name: gold_<chain>_<type>_vw
    description: "Shadow view for <chain> <type> — validates Gold-to-view migration (selects from <parent_layer>)"
    config:
      materialized: view
      database: GOLD
      schema: <CHAIN_UPPER>
```

No tests on VW models during the shadow period — they'll inherit tests when they replace the table models at cutover.

## Step 5: Append Production SQL (Clustering)

Append clustering registration SQL to `nextgen_dbt/documentation/gold_view_migration/production_sql_clusters.sql`.

If the file doesn't exist yet, create it with this header:

```sql
-- ============================================================
-- GOLD VIEW MIGRATION: Clustering Registration
-- ============================================================
-- Run the ALTER TABLE statements BEFORE deploying views
-- to ensure clustering is in place for day-1 performance.
--
-- After clustering converges (check with SYSTEM$CLUSTERING_INFORMATION),
-- merge the PR and run dbt to deploy the shadow views.
--
-- IMPORTANT: These statements only REGISTER clustering keys.
-- No tables are dropped. No Gold tables are modified.
-- ============================================================
```

Then append a per-chain section:

```sql

-- ============================================================
-- <CHAIN_UPPER>
-- ============================================================

-- Register clustering on parent tables
ALTER TABLE <DATABASE>.<CHAIN_UPPER>.<ALIAS> CLUSTER BY (block_date);
-- (one line per parent table: FACT_EVENTS, FACT_BLOCKS, FACT_TRANSACTIONS, FACT_TRACES)

-- Verify clustering convergence (target: average_depth < 5)
-- Run these periodically until converged:
-- SELECT SYSTEM$CLUSTERING_INFORMATION('<DATABASE>.<CHAIN_UPPER>.<ALIAS>', '(block_date)');
```

Where:
- `<DATABASE>` is `BRONZE` or `SILVER` (from the parent model's config)
- `<CHAIN_UPPER>` is the chain name in uppercase
- `<ALIAS>` is the parent model's alias (e.g., `FACT_EVENTS`)

**Only include ALTER TABLE CLUSTER BY statements. No DROP TABLE. No modifications to existing Gold tables.**

## Step 6: Compile and Verify

Compile **both** the new VW models and the modified parent models:

```bash
cd ~/dbt/nextgen_dbt && source syncenv
dbt compile -s gold_<chain>_events_vw gold_<chain>_blocks_vw gold_<chain>_transactions_vw gold_<chain>_traces_vw bronze_<chain>_events bronze_<chain>_blocks bronze_<chain>_transactions bronze_<chain>_traces
```

For Silver-backed chains, substitute `silver_<chain>_*` for `bronze_<chain>_*` as appropriate.

Check compiled output in `target/compiled/`:
1. VW models compile as `CREATE VIEW` statements (not incremental)
2. View SELECTs reference the correct parent (Bronze or Silver)
3. Column list matches `gold_columns('evm', '<type>')` exactly
4. Parent models have `ALTER TABLE ... CLUSTER BY` in their post-hook output
5. **Existing Gold models are completely unchanged** — compile one to verify

If the chain has fewer than 4 fact types (e.g., no traces), adjust the compile command accordingly. Check `evm_chains_config()` for the chain's `available_facts`.

## Common Mistakes

| Mistake | Fix |
|---------|-----|
| Modifying existing Gold model | Create `_vw` file alongside — never touch the original |
| Using `cluster_by` instead of post-hook on parent | Post-hook avoids ORDER BY on full-refresh; use `set_clustering_key` |
| Forgetting to flatten Goldsky CTE | Silver-backed views should select directly from `ref()`, no CTE needed |
| Wrong alias (missing `_vw` suffix) | Alias must be `fact_<type>_vw` to coexist with the table |
| Including WHERE clause in view | Views don't filter — remove all `build_date_cte_filter` references |
| Including `{% set lookback_days %}` in view | Remove — not needed without incremental filtering |
| Adding production DROP TABLE statements | Never. Only ALTER TABLE CLUSTER BY goes in production SQL |
| Running against chain still on merge strategy | Check prerequisites — run `/migrate-chain-to-delete-insert` first |
| Duplicate post-hook on parent | Check if parent already has `set_clustering_key` before adding |
