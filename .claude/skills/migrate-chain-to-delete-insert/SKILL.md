---
name: migrate-chain-to-delete-insert
description: Use when migrating a nextgen EVM chain's incremental strategy from merge to delete+insert — covers RAW through Gold layers, expression-based keys for RAW, hash filter removal, and compilation verification
argument-hint: "<chain_name> (e.g., ethereum, kaia, abstract)"
---

# Migrate Chain to Delete+Insert

Convert a nextgen EVM chain's models from merge to delete+insert incremental strategy. Shifts from row-level unique keys + hash-based change detection to date-partition grain DELETE+INSERT.

**Reference implementation:** `nextgen_dbt/models/chains/evm/ethereum/flipside/` (PR that established this pattern).

## Step 1: Discover Models

Find all incremental models for the chain:

```bash
grep -l 'incremental_strategy' nextgen_dbt/models/chains/evm/<chain>/**/*.sql
```

Classify by layer (RAW, Bronze, Silver, Gold). Note:
- **Disabled models** (`enabled=false`): Skip — no changes needed
- **Views** (`materialized="view"`): Skip — no incremental config
- **Genesis transactions**: Special handling (see Step 3)
- **Active Silver models**: Rare — most are disabled. Check for UNION logic.

## Step 2: RAW Layer — Expression-Based Key

RAW is a pure sync — no computed columns allowed. Use `block_timestamp::date` as a **computed expression** in unique_key. dbt templates it directly into SQL with no column validation.

**Config changes (all RAW models):**

| Config Key | Before | After |
|-----------|--------|-------|
| `unique_key` | row-level (e.g., `["tx_hash", "event_index"]`) | `"block_timestamp::date"` |
| `incremental_strategy` | `"merge"` | `"delete+insert"` |
| `merge_exclude_columns` | present | **remove entirely** |
| `incremental_predicates` | unchanged | unchanged |

**No SQL body changes.** The CTE filter (`build_date_cte_filter`) stays.

**Why the expression works:** dbt docs define unique_key as "A column name or expression". The `default__get_delete_insert_merge_sql` macro (in `global_project/.../merge.sql`) does `unique_key|join(', ')` and templates it into `WHERE ({{ unique_key_str }}) IN (SELECT DISTINCT {{ unique_key_str }} FROM staging)`. `block_timestamp::date` is valid Snowflake CAST syntax.

## Step 3: Bronze Layer — Remove Hash Filter + Shift Key

**Config changes (all Bronze models):**

| Config Key | Before | After |
|-----------|--------|-------|
| `unique_key` | row-level | `"block_date"` |
| `incremental_strategy` | `"merge"` | `"delete+insert"` |
| `merge_exclude_columns` | present | **remove entirely** |

**SQL changes:**
- **Remove** the `where {{ build_hash_based_filter(...) }}` clause at the end of each model
- **Remove** associated comment lines (e.g., "Returns hash check on incremental...")
- **Keep** the `source_row_hash` computation in SELECT (used downstream, useful for debugging)

### Genesis Transactions (if present)

Replace the merge-specific anti-join pattern:

```jinja
{# BEFORE — merge anti-join #}
{% if is_incremental() %}
    where tx_hash not in (select transaction_hash from {{ this }})
{% endif %}

{# AFTER — date CTE filter #}
where {{ build_date_cte_filter(date_column='block_timestamp', lookback_days=lookback_days) }}
```

**Why:** Genesis data (e.g., 2015-07-29) is outside the 3-day lookback. On incremental, the CTE filter excludes it (staging is empty, DELETE+INSERT are no-ops). On full refresh (`lookback_days=none`), returns `1=1`, loading all rows.

Also remove the trailing `where {{ build_hash_based_filter(...) }}`.

## Step 4: Silver Layer — Remove Hash Filter + Shift Key

Same config changes as Bronze. Remove trailing hash filter.

**Keep intact:** Genesis UNION logic (`{% if not is_incremental() %} union all ... {% endif %}`). Genesis only loads on full refresh — this is correct with delete+insert.

## Step 5: Gold Layer — Remove Hash Filter + Shift Key

**Config changes (all Gold models):**

| Config Key | Before | After |
|-----------|--------|-------|
| `unique_key` | row-level | `"block_date"` |
| `incremental_strategy` | `"merge"` | `"delete+insert"` |
| `merge_exclude_columns` | present | **remove entirely** |
| `cluster_by` | `["block_date"]` | unchanged (aligns with unique_key) |

**Prerequisite check:** Before removing the hash filter, verify each Gold model's CTE already has `build_date_cte_filter`. Without it, the staging table reads the ENTIRE upstream table (billions of rows at Ethereum scale). The hash filter was the only thing scoping the data — removing it without a CTE date filter is a performance disaster.

**SQL changes:**
- Remove `where {{ build_hash_based_filter(...) }}` or `and {{ build_hash_based_filter(...) }}`
- **Watch for `and` vs `where`:** Models reading directly from bronze with inline WHERE (no CTE) use `and` for the hash filter. Remove only the `and` line, keeping the `where {{ build_date_cte_filter(...) }}`.

## Step 6: Update schema.yml Files

Each layer's `schema.yml` declares `config:` blocks that mirror the model SQL config. These must be updated to match.

For each `schema.yml` in the chain's directory tree:
- Update `unique_key` to match the model (e.g., `block_date` or `"block_timestamp::date"`)
- Update `incremental_strategy` to `delete+insert`
- Remove `merge_exclude_columns` lines entirely

```bash
grep -rn 'incremental_strategy: merge' nextgen_dbt/models/chains/evm/<chain>/**/schema.yml
```

If any results remain, update them. Stale schema docs are misleading even though dbt defers to the model SQL config.

**Note:** Not all layers' schema.yml files have `merge_exclude_columns` — gold and raw may never have had it. Only remove where present; absence is not an error.

## Step 7: Verify

```bash
cd ~/dbt/nextgen_dbt && source syncenv
dbt compile -s tag:<chain>
```

Check compiled SQL in `target/compiled/` for each model:
1. No `build_hash_based_filter` or `source_row_hash NOT IN` remnants
2. No `merge_exclude_columns` in config
3. `block_date` or `block_timestamp::date` as unique_key
4. Predicates intact with `dbt_internal_dest.` prefix
5. Genesis model uses `build_date_cte_filter` (not `NOT IN`)

Dev run — `+` pulls all upstream (RAW → Bronze → Silver → Gold):
```bash
dbt run -s +gold_<chain>_blocks +gold_<chain>_transactions +gold_<chain>_traces +gold_<chain>_events --vars '{"lookback_days": 1}'
```

## ingested_at Semantic Change

With merge + `merge_exclude_columns: [ingested_at]`, `ingested_at` was write-once (set on first insert, never updated). With delete+insert, rows in the lookback window are deleted and reinserted on every run, so `ingested_at` refreshes to `current_timestamp` each time.

Update `ingested_at` descriptions in `schema.yml` from "never changes" to reflect the new behavior. If downstream consumers treat `ingested_at` as "first seen" time, this is a breaking change — use `block_timestamp` for that instead.

## Common Mistakes

| Mistake | Fix |
|---------|-----|
| Forgetting to remove `merge_exclude_columns` | dbt errors with delete+insert if present — remove entirely |
| Removing `source_row_hash` column from SELECT | Only remove the WHERE clause that uses it, not the column itself |
| Missing genesis `NOT IN` pattern in Bronze | Replace with `build_date_cte_filter` — check all Bronze models |
| Editing disabled Silver stubs | Skip `enabled=false` models — no changes needed |
| Using `and` instead of `where` (or vice versa) for hash filter removal | Check if the hash filter is the first or additional WHERE clause |
| Forgetting to update `schema.yml` config blocks | Search for `incremental_strategy: merge` in all schema.yml files for the chain |
| Leaving `merge_exclude_columns` in `schema.yml` | Remove entirely — not applicable to delete+insert |
| Removing hash filter from Gold without CTE date filter | Verify Gold CTE has `build_date_cte_filter` BEFORE removing hash filter — without it staging reads the entire upstream table |
