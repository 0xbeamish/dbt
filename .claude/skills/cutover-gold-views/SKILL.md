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

## Before Starting: Pause Dagster Gold Jobs

**If Dagster runs Gold models from main while this skill is executing, it will DROP your views and create 3-day tables -- data loss.**

Before starting the cutover:
1. **Pause any Dagster jobs that run Gold per-chain models** (e.g., `dbt run -s gold_<chain>_*`). This is not optional.
2. Keep Dagster paused until the PR with `materialized: view` is merged to main (Step 11).

**Two distinct windows to understand:**
- **User-facing outage** (~10-30 seconds): Between Step 6 (rename) and Step 7 (views created), queries against `GOLD.<CHAIN>.FACT_*` fail. This is brief and unavoidable.
- **Dagster risk window** (hours): From Step 6 until the PR is merged to main. If Dagster runs old incremental code from main during this window, it detects a type mismatch (VIEW where it expects TABLE), drops the views, and creates new tables with only 3 days of data.

This was learned from the Ethereum batch cutover where 7 chains were affected: views were deployed successfully, but the code wasn't merged yet. Dagster ran the old incremental models from main, detected a type mismatch (VIEW where it expected TABLE), dropped the views, and created new tables with only 3 days of data.

## Execution Order (Critical)

This skill makes **both code changes and Snowflake changes**. The ordering prevents data loss:

```
Step 0:    Pause Dagster Gold jobs
Steps 1-4: Code changes (local files only)
Step 5:    Compile and verify (confirm code is correct)
Step 6:    Rename Gold tables in Snowflake (backup)
Step 7:    Deploy views via dbt run --target prod
Step 8:    Verify views serve data correctly
Step 9:    Write cleanup SQL to file (for later manual execution)
Step 10:   Commit code changes (only after Snowflake state is correct)
Step 11:   Merge PR and resume Dagster jobs
```

**Why this order:** Code changes must be in place before `dbt run`, but Snowflake must be correct before code is committed. If Dagster auto-deploys from a merged PR before the rename runs, dbt would DROP the Gold table with no backup — permanent data loss. By executing rename + deploy within the skill, we guarantee the backup exists before any table is replaced.

**Why Dagster must be paused:** Even after Step 7 deploys views, if the PR isn't merged yet, Dagster still runs old code from main. The old code expects incremental tables, sees views instead, drops them, and recreates 3-day tables. Dagster must stay paused until the PR with `materialized: view` is merged to main.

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

Record for each model:
- Fact type (events, blocks, transactions, traces)
- Parent ref and layer (Bronze or Silver)
- Parent database config (`BRONZE` or `SILVER`)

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

**The alias stays `fact_events` (not `fact_events_vw`).** Step 6 renames the table out of the way so dbt creates the view fresh with no naming conflict.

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

**Orphan VW views in Snowflake:** The `_vw` views (`GOLD.<CHAIN>.FACT_EVENTS_VW`, etc.) will persist in Snowflake after the files are deleted — dbt no longer manages them. Include DROP VIEW statements in the cleanup SQL (Step 9).

## Step 5: Compile and Verify

Compile before touching Snowflake — confirm the code changes are correct:

```bash
cd ~/dbt/nextgen_dbt && source syncenv
dbt compile -s gold_<chain>_events gold_<chain>_blocks gold_<chain>_transactions gold_<chain>_traces
```

Verify:
1. Gold models compile as `CREATE VIEW` statements
2. **No `_vw` models remain** in compiled output
3. Compile the unified model to confirm UNION ALL resolves: `dbt compile -s fact_evm_events`
4. The UNION ALL branch for this chain references the same model name as before

**If compilation fails**, try `--no-partial-parse` first — deleting VW files (Step 4) can leave stale entries in dbt's partial parse cache. If it still fails, STOP and fix the code before proceeding to Snowflake operations.

## Step 6: Rename Gold Tables in Snowflake (Backup)

**This step executes SQL in Snowflake.** `ALTER TABLE RENAME` is not a DROP or CREATE — it is permitted by CLAUDE.md.

Naming convention: `MAT_<TABLE_NAME>_<YYYYMMDD>` (e.g., `MAT_FACT_EVENTS_20260408`).

Execute each rename via snowsql and verify it succeeded:

```bash
snowsql -c artemis -q "ALTER TABLE GOLD.<CHAIN_UPPER>.FACT_<TYPE> RENAME TO GOLD.<CHAIN_UPPER>.MAT_FACT_<TYPE>_<YYYYMMDD>;"
```

Run one per fact type. After ALL renames, verify the tables exist at their new names:

```sql
SELECT table_name, table_type
FROM GOLD.INFORMATION_SCHEMA.TABLES
WHERE table_schema = '<CHAIN_UPPER>'
  AND (table_name LIKE 'MAT_FACT_%' OR table_name LIKE 'FACT_%')
ORDER BY table_name;
```

**Expected result:** `MAT_FACT_*` tables exist, original `FACT_*` names are gone (except `*_VW` views from the shadow step).

### Gate check: verify ALL renames succeeded

**If any rename failed, STOP IMMEDIATELY.** Do not proceed to Step 7. Diagnose the failure — the most common cause is a permissions issue or the table not existing at the expected name. Rollback any successful renames:

```sql
-- Rollback a single rename
ALTER TABLE GOLD.<CHAIN_UPPER>.MAT_FACT_<TYPE>_<YYYYMMDD> RENAME TO GOLD.<CHAIN_UPPER>.FACT_<TYPE>;
```

### Rollback reference (if needed after Step 7)

If Step 7 fails after renames succeed, the tables are renamed but views don't exist. To restore:

```sql
-- For each fact type:
DROP VIEW IF EXISTS GOLD.<CHAIN_UPPER>.FACT_<TYPE>;
ALTER TABLE GOLD.<CHAIN_UPPER>.MAT_FACT_<TYPE>_<YYYYMMDD> RENAME TO GOLD.<CHAIN_UPPER>.FACT_<TYPE>;
```

Print this rollback SQL to the user when executing Step 6 so they have it ready.

## Step 7: Deploy Views

With tables renamed out of the way, deploy the views:

```bash
cd ~/dbt/nextgen_dbt && source syncenv
dbt run -s gold_<chain>_events gold_<chain>_blocks gold_<chain>_transactions gold_<chain>_traces --target prod
```

This creates views at the original table names (e.g., `GOLD.ETHEREUM.FACT_EVENTS`). Since the tables were renamed, dbt creates fresh views with no conflict — no auto-drop needed.

**Brief outage window:** Between Step 6 (rename) and Step 7 (views created), the `FACT_*` names don't exist in Snowflake. Queries against the unified `GOLD.EVM.FACT_*` tables will fail for this chain during this window (~10-30 seconds). This is unavoidable but brief. For high-traffic chains, consider running during low-traffic hours.

**If dbt run fails:** Print the rollback SQL from Step 6 and STOP. The user must either fix and re-run, or rollback the renames to restore the tables.

## Step 8: Verify Deployment

After dbt succeeds, confirm the cutover is correct:

```sql
-- Verify: original names are now VIEWs, backups are TABLEs
SELECT table_name, table_type
FROM GOLD.INFORMATION_SCHEMA.TABLES
WHERE table_schema = '<CHAIN_UPPER>'
  AND (table_name LIKE 'FACT_%' OR table_name LIKE 'MAT_FACT_%')
ORDER BY table_name;
```

**Expected:**
- `FACT_BLOCKS` → VIEW
- `FACT_EVENTS` → VIEW
- `FACT_TRACES` → VIEW
- `FACT_TRANSACTIONS` → VIEW
- `MAT_FACT_BLOCKS_<YYYYMMDD>` → BASE TABLE
- `MAT_FACT_EVENTS_<YYYYMMDD>` → BASE TABLE
- `MAT_FACT_TRACES_<YYYYMMDD>` → BASE TABLE
- `MAT_FACT_TRANSACTIONS_<YYYYMMDD>` → BASE TABLE
- `FACT_*_VW` → VIEW (orphans, cleaned up in Step 9)

Quick data sanity check — verify a view serves data:

```sql
SELECT COUNT(*) FROM GOLD.<CHAIN_UPPER>.FACT_EVENTS WHERE block_date = CURRENT_DATE - 1;
```

**If verification fails:** Print rollback SQL and STOP.

## Step 9: Write Cleanup SQL

Write cleanup SQL to a **per-chain file**: `nextgen_dbt/documentation/gold_view_migration/cleanup/<chain>_cleanup.sql`.

Create the `cleanup/` directory if it doesn't exist.

This SQL is run **later, after the cutover is confirmed stable** (not immediately). The backup tables consume storage until dropped. These are DROP/CREATE operations that must be run manually by the user — not executed by Claude.

File content:

```sql

-- ============================================================
-- <CHAIN_UPPER> — Post-cutover cleanup
-- Run after cutover is confirmed stable (not immediately)
-- ============================================================

-- Drop backup tables (storage reclamation)
DROP TABLE IF EXISTS GOLD.<CHAIN_UPPER>.MAT_FACT_EVENTS_<YYYYMMDD>;
DROP TABLE IF EXISTS GOLD.<CHAIN_UPPER>.MAT_FACT_BLOCKS_<YYYYMMDD>;
DROP TABLE IF EXISTS GOLD.<CHAIN_UPPER>.MAT_FACT_TRANSACTIONS_<YYYYMMDD>;
DROP TABLE IF EXISTS GOLD.<CHAIN_UPPER>.MAT_FACT_TRACES_<YYYYMMDD>;

-- Drop orphan shadow views (dbt no longer manages these)
DROP VIEW IF EXISTS GOLD.<CHAIN_UPPER>.FACT_EVENTS_VW;
DROP VIEW IF EXISTS GOLD.<CHAIN_UPPER>.FACT_BLOCKS_VW;
DROP VIEW IF EXISTS GOLD.<CHAIN_UPPER>.FACT_TRANSACTIONS_VW;
DROP VIEW IF EXISTS GOLD.<CHAIN_UPPER>.FACT_TRACES_VW;

-- Rollback (if needed — drop views, rename tables back):
-- DROP VIEW IF EXISTS GOLD.<CHAIN_UPPER>.FACT_EVENTS;
-- ALTER TABLE GOLD.<CHAIN_UPPER>.MAT_FACT_EVENTS_<YYYYMMDD> RENAME TO GOLD.<CHAIN_UPPER>.FACT_EVENTS;
-- (repeat for each fact type)
```

Only include fact types that exist for the chain. Print the cleanup SQL to the user.

## Step 10: Commit Code Changes

**Only commit after Steps 6-8 are complete and verified.** The Snowflake state (views serving data, backup tables preserved) is already correct. The commit captures the code changes that match.

If the commit is part of a PR, note in the PR description that the Snowflake cutover has already been executed — the PR is capturing code state, not triggering a deploy.

## Step 11: Merge PR and Resume Dagster

**Do this immediately after Step 10.** The Dagster risk window is open until the PR is merged.

1. Push the branch and open (or update) the PR
2. Merge the PR to main — this is the critical step that closes the Dagster risk window
3. Verify Dagster picks up the new code: the next Gold job run should show `materialized: view` (trivially fast, ~0s per model)
4. Resume Dagster Gold jobs that were paused in Step 0

**After merge,** Dagster Gold runs are harmless no-ops — dbt refreshes the view definition (~0s). The parent Bronze/Silver models still need their regular incremental runs — those are unchanged. Consider removing cut-over chains from Gold-layer Dagster jobs to avoid wasted compute, or leave them (trivially fast).

## Common Mistakes

| Mistake | Fix |
|---------|-----|
| Not pausing Dagster before cutover | Dagster runs old incremental code from main, drops views, creates 3-day tables. Pause Gold jobs before Step 6, resume after PR merge |
| Committing code before executing Snowflake rename + deploy | Follow execution order: code changes → compile → rename → deploy → verify → THEN commit |
| Changing the alias to include `_vw` | Alias must stay `fact_<type>` (no suffix) so the Snowflake object name is unchanged |
| Forgetting to delete `_vw` shadow models | They'll cause duplicate views in Snowflake if left behind |
| Leaving tests on Gold view entries | Views full-scan underlying table — strip all tests, verify parent has coverage |
| Proceeding to dbt run after rename failure | STOP and diagnose. Partial renames + dbt run = some tables dropped without backup |
| Running cleanup SQL immediately after cutover | Keep backups for at least a few days. Cleanup is for after stability is confirmed |
| Modifying `evm_chains_config` model_ref | Not needed — the filename didn't change, so the ref resolves the same way |
