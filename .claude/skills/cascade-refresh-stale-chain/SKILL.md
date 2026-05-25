---
name: cascade-refresh-stale-chain
description: "Use when a unified `fact_evm_*` (or any per-VM `_all` consumer) fails with `invalid number of result columns for set operator input branches` and the branch with the wrong column count maps to a specific chain. Diagnoses the cause as gold-schema drift between per-chain Gold tables/views and the macro that generates the unified UNION ALL, and walks through a surgical per-chain re-materialization that restores schema alignment without rebuilding the unified table."
---

# Cascade Refresh — Stale Chain

The unified cross-chain fact tables (`GOLD.<VM>.FACT_TRANSACTIONS`, `FACT_BLOCKS`, `FACT_EVENTS`, `FACT_TRACES`) are built by macro-generated UNION ALL over per-chain Gold tables/views (`GOLD.<CHAIN>.FACT_TRANSACTIONS`, …). Snowflake requires every branch of a UNION ALL to project the same column count. When the macro that defines the unified column set (`gold_columns` / `gold_schema`) is widened and the per-chain side is not re-materialized in lockstep, the cross-chain UNION ALL fails compile with a column-count error and the chain whose per-chain physical object is stuck on the old schema is the offending branch.

This skill is the recovery runbook for that class of failure. It is also the operational checklist to run *before* widening `gold_schema()` — confirm every active chain has a Dagster-scheduled job that will roll its per-chain Gold object forward, so the schema change lands cleanly.

**Persona:** Pipeline engineer or data engineer triaging a failed cross-chain unified `dbt build`. Surgical, one chain at a time, snowflake-side verification before and after.

## Reconciliation against existing skills

This skill was authored after surveying `.claude/skills/` to confirm it does not reinvent the wheel. The primary candidate for overlap is `/onboard-nextgen-chain` — the 20-stage orchestrator that wraps the entire per-chain authoring + materialization workflow. Boundary check:

| Aspect | `/onboard-nextgen-chain` (and its 20 stage skills) | This skill |
|---|---|---|
| **Trigger** | A new EVM chain needs to be onboarded end-to-end (or a partial-onboarded chain needs to resume) | A *previously onboarded* chain's unified `fact_<vm>_<fact_type>` consumer fails compile with the col-count error after `gold_schema()` was widened |
| **Lifecycle stage** | Onboarding — author files, ratify config, first materialization, validation across 20 sequential stages | Post-onboarding recovery — runs only when the per-chain Gold object's stored column projection lags the macro |
| **Target** | Mostly `--target dev` for materialization stages; explicit "NEVER use `--target prod`" rule across `/materialize-*` children | `--target prod` (the cross-chain consumer that's failing lives in prod) |
| **Selection scope** | Per-chain group selectors (`group:<chain>`) or per-asset model names; covers the entire RAW→Bronze→Silver→Gold→`fact_evm_*` cascade for a chain | Narrow: `gold_<chain>_<blocks|events|transactions|traces>` only — the Gold-layer views/tables whose stored column lists are stuck on the old schema |
| **Sequencing** | Linear 20-stage workflow with PR boundary between Stages 7 and 8 | Single recovery loop — diagnose stale chain → refresh per-chain Gold object(s) → validate unified consumer compiles |
| **Persona** | Engineer onboarding a chain that doesn't yet exist in prod | Engineer (often on-call) triaging a failed prod cross-chain build |

**No duplicated procedure.** `/onboard-nextgen-chain` Stage 6 (`/materialize-chain`) runs the per-chain models in DEV and explicitly forbids `--target prod`; this skill runs the prod-target Gold-layer subset and never touches RAW/Bronze/Silver authoring or the per-asset `core/evm/fact_*` consumers. Stages 8–20 of `/onboard-nextgen-chain` cover unified-consumer enablement + per-asset materialization for a new chain; this skill never enables a fact type or invokes the consumers it covers — it only restores the Gold layer underneath them.

**No duplication of incident-fix orchestration.** `/fix-data-alerts` and `/investigate-alert` are the diagnostic entry points when an alert fires; either may route to this skill as the canonical fix path once the error signature in *Failure signature* below is identified. Boundary: those skills own "is this the right fix?"; this skill owns "given this is the right fix, execute it surgically."

**Closest persona/discipline sibling:** `/reset-metadata-recency-chains` — also a prod-target surgical recovery with snow sql before/after verification, but on a different physical layer (`CORE.REGISTRY.METADATA_RECENCY` vs per-chain Gold). Cross-linked in *Step 5 — Registry / watermark side-effects* for cases where both layers need recovery.

**Reconciliation conclusion: standalone-skill standing — option (b).** No existing skill addresses the failure class of "per-chain Gold object's stored column projection lags `gold_schema()` macro emission, breaking unified UNION ALL compile." Adjacent skills are lifecycle-different (onboarding), target-different (dev), or layer-different (registry). Option (a) restructure-to-delegate is ruled out — there is no existing skill that could carry the recovery procedure without losing its specifics. Option (c) consolidation is ruled out — this skill should not fold into `/onboard-nextgen-chain` (different lifecycle + target) or into `/fix-data-alerts` (different abstraction level).

Cross-links the skill body sets up:

- `/fix-data-alerts` + `/investigate-alert` — orchestrators that route here when the error signature matches.
- `/reset-metadata-recency-chains` — companion for the rare cascade case where a registry watermark also needs reset.
- `/onboard-nextgen-chain` (and its stage children) — referenced for upstream-lifecycle context to clarify what this skill is *not* (it never authors models, never enables fact types, never runs in dev).

## Failure signature

`dbt build` of any unified `fact_<vm>_<fact_type>` model errors with:

```
Database Error in model fact_<vm>_<fact_type>
SQL compilation error:
invalid number of result columns for set operator input branches,
expected N, got M in branch K
```

- `expected N` = column count of the branch the macro emits first (branch 1, almost always the canonical reference chain — e.g., `ethereum` for EVM).
- `got M` = column count of the stale branch.
- `branch K` = the K-th `select * from ref(model)` block emitted by `build_evm_union_all_sql` (or its per-VM sibling). K maps to the K-th entry in the active-chain list inside `evm_chains_config()` after filtering by `enabled_facts: <fact_type>` and `only_run_chains`.
- `N - M` is the count of columns added to `gold_schema()` since the stale branch was last materialized.

If `expected` is smaller than `got`, the stale chain is on the *new* schema and a different chain (or the macro itself) is stuck on the old schema — the same diagnosis applies in reverse.

## Root cause class — schema drift in a macro-driven UNION

The cross-chain UNION ALL is regenerated *at compile time* from `gold_schema()` whenever the unified model materializes. The per-chain branches are *physical Snowflake objects* whose stored column list was frozen the last time their `gold_<chain>_<fact_type>` model materialized — for views that's the last `CREATE OR REPLACE VIEW`; for tables that's the last `CREATE OR REPLACE TABLE` (full-refresh) or column-adding incremental.

A widening edit to `gold_schema()` therefore needs *every active per-chain Gold object* to re-materialize before the unified consumer compiles. The drift modes:

| Per-chain materialization | Schema rollover trigger |
|---|---|
| `view` | Any `dbt run -s gold_<chain>_<fact_type>` (CREATE OR REPLACE VIEW is the only mechanism — incremental does not apply). |
| `table` (full-refresh) | `dbt run -s … --full-refresh` (gated by `allow_full_refresh_evm_unified` and per-chain protection vars). |
| `incremental table` | Incremental load via `on_schema_change="append_new_columns"` if configured, else needs full-refresh. |

Drift fires when any active chain in `evm_chains_config()` lacks a scheduled run path that triggers one of the rollovers above between the gold_schema widening and the next unified-model run. Common shapes:

- Chain enabled in `evm_chains_config()` but no companion Dagster per-chain job → views never re-CREATE.
- Per-chain job exists but has been failing → table not advanced.
- Per-chain materialization is `incremental` table without `append_new_columns` → schema change needs an explicit `--full-refresh`.
- Manual one-shot run of `gold_schema()` widening landed without firing the downstream per-chain rebuilds.

## Participating macros — behaviors that matter for this recovery

| Macro (file) | Role in the cascade | Why it matters here |
|---|---|---|
| `gold_schema()` (`nextgen_dbt/macros/config/gold_schema.sql`) | Single source of truth for Gold column lists, keyed by `(vm_type, fact_type)`. Returns a Python dict literal. | Widening this dict is the trigger event. Every per-chain Gold model that calls `gold_columns(vm_type, fact_type)` will emit the new column list on its next CREATE OR REPLACE. |
| `gold_columns(vm_type, fact_type)` (`nextgen_dbt/macros/evm/gold_columns.sql`) | Looks up `gold_schema()[vm_type][fact_type]`, joins with `,\n    `, emits as a SELECT projection. Raises compiler error if the slot is empty. | Macro expansion happens at dbt parse/compile time, NOT at Snowflake query time. The string the macro emits is baked into the per-chain object's stored SQL. Views do NOT re-resolve the macro on every SELECT. |
| `build_evm_union_all_sql(fact_type, lookback_days, fully_backfill_chains, only_run_chains)` (`nextgen_dbt/macros/evm/build_evm_union_all_sql.sql`) | Iterates `evm_chains_config()` filtered by `enabled_facts: <fact_type>` and `only_run_chains`. Emits `select *, <_dbt_load_type> from {{ ref(<model_ref>_<fact_type>) }}` joined by `UNION ALL`. Detects new vs existing chains by querying `{{ this }}` for distinct chains and full-loads new ones. | Determines the *expected* branch shape: each branch projects the per-chain source columns plus exactly one `_dbt_load_type` constant. Branch ordering matches the order in `evm_chains_config()` (gnosis-style disabled chains skipped). The branch index in the error message is positional in this filtered list. |
| `evm_chains_config()` (`nextgen_dbt/macros/config/evm_chains_config.sql`) | The per-VM chain registry: `name`, `model_ref`, `available_facts`, `enabled_facts`. | Authoritative list of which chains *should* be in the unified UNION. Any chain here with the failing `fact_type` in `enabled_facts` must have a physical per-chain Gold object whose column count matches the current `gold_columns` emit. |
| `all_chains_config()` (`nextgen_dbt/macros/config/all_chains_config.sql`) | Composes EVM + per-VM sibling configs into one canonical enum. | Source-of-truth for `validate_chain_names` enum checks. Cross-reference when verifying a chain slug. |
| `chain_assignment(chain_name, vm_type)` (`nextgen_dbt/macros/chain_assignment.sql`) | Bronze-side CTE that pins `(artemis_chain_id, chain, vm_type)` onto every raw row via lookup against `gold_chains_metadata` filtered to one (chain, vm_type, is_current=TRUE) tuple. Both args REQUIRED. | If you are introducing a brand-new chain or fixing a stale Bronze that drives a Gold rebuild, `vm_type` must be passed at the call site. Multi-VM chains (Tron → tvm+evm; Sei → cosmos+evm) hold two SCD2-current rows and will fan out 2× without the `vm_type` filter. |
| `require_string_list(raw, var_name)` (`nextgen_dbt/macros/utils/require_string_list.sql`) | Shape-validates list-of-strings vars. `none`/`''` → `[]`; bare string / mapping → compiler error with corrective `--vars` hint. | Always wraps a `var('…', [])` read at the call site. Returns a NEW list — do NOT call inside macros that depend on in-place mutation of the caller's list. |
| `validate_chain_names(chain_list, var_name)` (`nextgen_dbt/macros/utils/validate_chain_names.sql`) | Enum-validates every name in `chain_list` against `all_chains_config()`. Empty list is the "all chains" sentinel (skip). Compiler error on unknown names; emits full canonical list in the error. | Call immediately after `require_string_list` for any var that names chains. Catches typos like `'eth'` instead of `'ethereum'` at compile time. |
| `get_lookback_days(default_days=3, test_mode_days=1)` (`nextgen_dbt/macros/utils/get_lookback_days.sql`) | Resolves the effective lookback window. Priority: explicit `var('lookback_days')` > `test_mode=true` (=> `test_mode_days`) > `flags.FULL_REFRESH` (=> `none`) > `default_days`. | Returns `none` under `--full-refresh`. `none` flows into `build_chain_date_pred_filter` and produces `1=1` — i.e., scans all target data. The recovery for a stale chain typically does NOT need `--full-refresh`; default 3-day lookback is the right scope when only the schema needs to roll forward on a view. |
| `build_chain_date_pred_filter(lookback_days, fully_backfill_chains, only_run_chains, date_column='block_date', target_has_chain_column=true)` (`nextgen_dbt/macros/incremental/build_chain_date_pred_filter.sql`) | Emits the `incremental_predicates` clause for MERGE/delete+insert: `dbt_internal_dest.<date_col> >= dateadd(day, -<lookback+1>, sysdate()::date)` with optional `OR LOWER(dbt_internal_dest.chain) IN (...)` for backfill chains and outer `AND LOWER(...) IN (...)` for `only_run_chains`. | The predicate runs at MERGE time on the target side. `dbt_internal_dest.` prefix is required by dbt. Uses `LOWER(chain)` discipline symmetrically with `build_chain_in_clause` on the CTE side. Returns `1=1` when `lookback_days is none`. Chainless target cubes pass `target_has_chain_column=false` to suppress chain references. |
| `dynamic_warehouse_prehook(small_warehouse, large_warehouse)` (`nextgen_dbt/macros/snowflake/hooks/dynamic_warehouse_prehook.sql`) | `pre_hook` that selects warehouse at run time. Priority: `var('override_warehouse')` > `test_mode=true` (=> small) > `flags.FULL_REFRESH` (=> large) > default (=> small). | A surgical per-chain re-materialization runs through this hook. If you must rebuild a large per-chain table under `--full-refresh`, expect the LARGE warehouse to spin up. `override_warehouse` is the surgical escape hatch for ad-hoc runs. |
| `set_clustering_key(columns)` (`nextgen_dbt/macros/snowflake/hooks/set_clustering_key.sql`) | `post_hook` that emits `ALTER TABLE {{ this }} CLUSTER BY (...)`. Required string-wrapped syntax (`"{{ set_clustering_key([...]) }}"`) so `{{ this }}` resolves at execute time, not parse time. | Replaces dbt's `cluster_by` config to avoid the implicit `ORDER BY` in CTAS that spills memory on 50B+ row tables. Snowflake Automatic Clustering reorganizes incrementally in the background. Trade-off: post-full-refresh clustering is not immediate. |
| `update_metadata_recency(dimension_name, consumer_model, dimension_fqn, processed_chains, enable_var, cadence)` (`nextgen_dbt/macros/snowflake/hooks/update_metadata_recency.sql`) | `post_hook` that advances `synced_through_ts` and `last_synced_at` in `CORE.REGISTRY.METADATA_RECENCY` for the consuming model. Uses hardcoded FQNs (post-hooks don't resolve `ref()`). Skips silently if the registry table doesn't exist. | Detection gate: only advances *new/epoch* chains (`synced_through_ts = '1970-01-01'`) by default; advances all chains when `var(enable_var, false)` is true. Cadence-aware clamp for `weekly`/`monthly` rollups. A per-chain rebuild that should advance the watermark must either be on an epoch row OR the consumer must be invoked with `enable_event_detection=true` (EVM) / `enable_stablecoin_detection=true` (SVM). |
| `allow_full_refresh_evm_unified` (var, default `false`; consumed in `nextgen_dbt/models/chains/evm/_all/fact_evm_*.sql`) | Gate var for `full_refresh=var('allow_full_refresh_evm_unified', false)` on the four unified EVM fact models. When false, the `--full-refresh` CLI flag is ignored and the model runs as a normal incremental. | The unified UNION ALL is one of the most expensive rebuilds in the warehouse. Schema drift recovery never needs to touch this — the per-chain side is where the fix lands. Only flip this var if you have explicit ratify to rebuild the cross-chain table itself. |

## Diagnostic procedure — confirm the stale chain

### 1. Map the failing branch index to a chain

Read `nextgen_dbt/macros/config/evm_chains_config.sql` (or the per-VM sibling for non-EVM cascades). The active-chain list is the macro's chains filtered to `fact_type ∈ enabled_facts`, in the order they appear in the config. Branch K maps to position K in that filtered list (1-indexed).

If `only_run_chains` was set on the run, the filter further restricts the list — confirm by reading the run command. For schedule-driven runs, `only_run_chains` is typically not set; the position is from the full active list.

### 2. Confirm the column-count delta against `gold_schema`

```sql
-- Replace <vm>_<fact_type> with e.g. evm.transactions
SELECT
    table_schema AS chain_schema,
    COUNT(*)     AS source_col_count
FROM GOLD.INFORMATION_SCHEMA.COLUMNS
WHERE table_catalog = 'GOLD'
  AND table_name = 'FACT_<FACT_TYPE_UPPER>'
GROUP BY table_schema
ORDER BY source_col_count ASC, table_schema
LIMIT 50;
```

Expected: every active chain's schema shows the same `source_col_count`. The outlier with the lower count is the stale chain. (The unified branch projects `source_col_count + 1` — the `+1` is the `_dbt_load_type` constant the macro appends.)

### 3. Confirm the missing columns

```sql
SELECT column_name
FROM GOLD.INFORMATION_SCHEMA.COLUMNS
WHERE table_catalog = 'GOLD'
  AND table_schema  = '<STALE_CHAIN_UPPER>'
  AND table_name    = 'FACT_<FACT_TYPE_UPPER>'
ORDER BY ordinal_position;
```

Compare against the column list in `gold_schema()` for `(vm_type, fact_type)`. The diff is the rollover gap.

### 4. Confirm staleness via `LAST_ALTERED`

```sql
SELECT table_schema, last_altered, row_count
FROM GOLD.INFORMATION_SCHEMA.TABLES
WHERE table_catalog = 'GOLD'
  AND table_name    = 'FACT_<FACT_TYPE_UPPER>'
ORDER BY last_altered ASC
LIMIT 50;
```

The stale chain's `last_altered` will lag the other chains by at least the time since the `gold_schema()` widening commit landed. Cross-reference against `git log nextgen_dbt/macros/config/gold_schema.sql` to confirm the commit that triggered the drift.

### 5. Confirm the orchestration gap (root-cause check)

In `gokustats-back-end/artemis_dagster/jobs/nextgen_transform_jobs/chain_jobs.py`, grep for `daily_nextgen_<chain>_job`. If the job does not exist, the stale chain has no scheduled materialization — this is the underlying root cause, and the per-chain re-materialization in Step 6 will recur on the next `gold_schema()` widening unless the Dagster job is added. See *Forward-compatibility* below.

If the job exists but its last run is FAILURE, the failure is upstream of the gold materialization — diagnose that job first; this skill covers only the schema-drift downstream symptom.

## Recovery procedure — surgical per-chain re-materialization

Placeholders:

- `<chain>` = lowercase chain slug as it appears in `evm_chains_config()` (e.g., `stable`, `tron`, `kaia`).
- `<vm>` = `evm`, `svm`, `movevm`, `nearvm`, `tvm`, `xrpl`, `cosmos` (matches the `chains/<vm>/<chain>/` directory).
- `<fact_type>` = one of `blocks`, `events`, `traces`, `transactions` (or other types declared in `gold_schema()[<vm>]`).

### 1. Identify the per-chain Gold model(s) to re-materialize

```bash
ls nextgen_dbt/models/chains/<vm>/<chain>/*/gold/
```

For each `gold_<chain>_<fact_type>.sql`, read the `materialized=` line. Typical:

- `materialized="view"` — re-materialize is a cheap CREATE OR REPLACE VIEW.
- `materialized="incremental"` with `on_schema_change="append_new_columns"` — incremental run will pick up new columns.
- `materialized="incremental"` (no `on_schema_change`) or `materialized="table"` — needs `--full-refresh` to re-create with the new schema. Check the model's `full_refresh=var('allow_full_refresh_*', false)` gate before running.

### 2. Run the per-chain Gold model(s) at the right scope

For view-materialized Gold models (the common case for the EVM thin-Gold path):

```bash
cd nextgen_dbt && dbt run \
    --select gold_<chain>_blocks gold_<chain>_events gold_<chain>_transactions \
    --target prod
```

Select every fact type whose unified consumer is broken, not just the one in the error. If `traces` is enabled for the chain, include `gold_<chain>_traces`. Read `enabled_facts` in `evm_chains_config()` to scope.

This will:

- Re-resolve `gold_columns(<vm>, <fact_type>)` at parse time against the current `gold_schema()`.
- Issue `CREATE OR REPLACE VIEW GOLD.<CHAIN>.FACT_<FACT_TYPE>` with the new column projection.
- `LAST_ALTERED` advances to the current timestamp.

Verify post-run with the Step 2 + Step 4 diagnostic queries — col counts and `last_altered` should now match the peer chains.

For incremental tables with `on_schema_change="append_new_columns"`, a normal incremental run is enough:

```bash
cd nextgen_dbt && dbt run \
    --select gold_<chain>_<fact_type> \
    --target prod
```

For tables/incrementals without `append_new_columns`, a gated full-refresh is required — surface to the operator for ratify before firing:

```bash
cd nextgen_dbt && dbt run \
    --select gold_<chain>_<fact_type> \
    --target prod \
    --full-refresh \
    --vars '{"allow_full_refresh_evm_unified": false, "allow_full_refresh_<scope>": true}'
```

(Replace `<scope>` with the model-specific full-refresh gate var; not all per-chain Gold models have a full-refresh gate — most EVM thin-Gold views do not.)

### 3. Confirm the unified consumer now compiles

Trigger the unified consumer with a narrow lookback to validate without paying the full incremental cost:

```bash
cd nextgen_dbt && dbt run \
    --select fact_<vm>_<fact_type> \
    --target prod \
    --vars '{"lookback_days": 1}'
```

If this completes without the column-count error, the drift is resolved. The next scheduled `daily_nextgen_<vm>_all_job` will succeed on its normal lookback.

If it fails with the same error pointing to a *different* branch, repeat Steps 1–4 of *Diagnostic* against the new branch index — multiple chains may be stale.

### 4. Forward-compatibility — close the orchestration gap

If the Step 5 *Diagnostic* check showed the chain has no `daily_nextgen_<chain>_job` in `chain_jobs.py`, this recovery will recur on the next `gold_schema()` widening. Add the job in a companion `gokustats-back-end` PR mirroring the per-chain pattern at `artemis_dagster/jobs/nextgen_transform_jobs/chain_jobs.py`:

```python
# <Chain> Jobs
daily_nextgen_<chain>_job = define_asset_job(
    "daily_nextgen_<chain>_job",
    tags={"owner": "<owner>"},
    selection=AssetSelection.groups("<chain>"),
)
daily_nextgen_<chain>_sensor = make_job_completion_sensor(
    job_to_watch="daily_nextgen_registry_job",
    job_to_run=daily_nextgen_<chain>_job,
)
```

The new sensor is auto-enrolled into `daily_nextgen_evm_all_sensor`'s watch list by `evm_all_jobs._discover_evm_chain_jobs()` — that helper introspects `vars(chain_jobs)` for sensors whose name ends with `_after_daily_nextgen_registry_job` (the auto-name shape from `make_job_completion_sensor`). No other wiring needed for EVM. Non-EVM cascades (SVM, TVM, MoveVM, NearVM, XRPL, Cosmos, Stellar) live under `nextgen_transform_jobs/` siblings — check the corresponding `<vm>_all_jobs.py` for the auto-discovery shape before adding.

### 5. Registry / watermark side-effects

A per-chain Gold view CREATE OR REPLACE does not interact with `CORE.REGISTRY.METADATA_RECENCY` — the registry tracks consumer-side processing (e.g., `decoded_events`, `token_transfers`), not per-chain Gold materialization. No registry writes are needed for Steps 1–4.

If the cascade recovery also requires re-running a registry-consuming model (e.g., a stale `decoded_events` row was the actual cause of the original schema gap because the consumer had not landed on a chain), the `/reset-metadata-recency-chains` skill is the canonical reset path. Do NOT handcraft `UPDATE`s against `CORE.REGISTRY.METADATA_RECENCY` — the `last_synced_at IS NEVER NULL` invariant is enforced by the registry's `not_null` test and the post-hook's epoch-branch detection keys on `'1970-01-01'::TIMESTAMP_NTZ`, not on `NULL`.

## DDL pattern — when surgical DELETE beats full-refresh

The unified cross-chain tables (`GOLD.<VM>.FACT_*`) are 50B+ row materializations clustered on `(artemis_chain_id, block_date)` via `set_clustering_key` post-hook. A `--full-refresh` on the unified consumer drops and rebuilds across every active chain — multi-hour at minimum, blast-radius spans the entire VM family. It is almost never the right answer for a single-chain drift.

The cheaper, surgical alternative when a single chain's rows in the unified table need to be discarded and re-loaded (rare — typically required only when the per-chain Gold side was corrupted, not when it was merely stale):

```sql
-- 1. Discard the stale chain's rows in the unified table
DELETE FROM GOLD.<VM>.FACT_<FACT_TYPE_UPPER>
WHERE LOWER(chain) = '<chain>';
```

```bash
# 2. Trigger a per-chain re-load through the unified consumer's
#    "new chain detection" branch. The macro sees the chain has zero
#    rows in {{ this }} and emits `where 1=1` for that branch only —
#    full historical pull for the named chain, lookback only for the rest.
cd nextgen_dbt && dbt run \
    --select fact_<vm>_<fact_type> \
    --target prod \
    --vars '{"fully_backfill_chains": ["<chain>"]}'
```

The `fully_backfill_chains` var widens the CTE-side filter to all-time for the named chain and adds the `OR LOWER(chain) IN (...)` clause to `build_chain_date_pred_filter`'s DELETE predicate, so the per-chain partition is scoped correctly in the MERGE/delete+insert.

**Sequencing constraint:** the per-chain Gold object (Step 1 of *Recovery*) must be on the current schema before this DELETE+`fully_backfill_chains` sequence — otherwise the UNION ALL still fails compile and the run aborts before any DELETE side-effect.

**Anti-pattern:** running the DELETE *without* the per-chain Gold refresh. The unified consumer will fail compile the moment the macro generates the UNION ALL, and the chain's rows are now gone with no immediate re-load path.

## Anti-patterns — do not do these

- **`--full-refresh` the unified consumer to "force a fresh start."** Multi-hour rebuild of every chain to fix one chain's drift. Always recover at the per-chain Gold layer first.
- **Handcraft an `ALTER TABLE GOLD.<CHAIN>.FACT_<FACT_TYPE> ADD COLUMN …` to backfill the missing column.** Side-steps the dbt model, leaves the model's emitted SQL out of sync with the physical schema on the next normal run. Re-materialize the model and let dbt own the DDL.
- **Re-edit `gold_schema()` to remove the new column and "unwiden" the schema.** Reverts the change rather than completing the rollover. Investigate which chain is stale; recover that chain.
- **Skip Step 5 of *Diagnostic* (orchestration-gap check).** Per-chain re-materialization is a one-time unblock if the chain has no scheduled job — the failure recurs on the next gold-schema widening. Always open the companion `gokustats-back-end` PR.
- **Disable the chain in `evm_chains_config()` to drop it from the UNION.** Hides the chain from cross-chain views and breaks any downstream that expects coverage. Disabling is only correct when the chain is genuinely deprecated, ratified by the operator who owns the chain.

## Pre-flight checklist when widening `gold_schema()`

Run this before merging any PR that adds a column to `gold_schema()`:

1. For each (`<vm>`, `<fact_type>`) being widened, list every chain in `<vm>_chains_config()` (or `evm_chains_config()` for EVM) with the type in `enabled_facts`.
2. For each chain, confirm `daily_nextgen_<chain>_job` exists in the relevant `gokustats-back-end/artemis_dagster/jobs/nextgen_transform_jobs/chain_jobs.py` (EVM) or per-VM `chain_jobs.py` sibling.
3. For each per-chain Gold model, confirm `materialized="view"` (rollover is automatic on next run) OR `materialized="incremental"` with `on_schema_change="append_new_columns"` OR explicit operator note that a `--full-refresh` will fire post-merge.
4. Communicate the merge → expected schedule of per-chain refresh → expected next unified-consumer run window. Cross-chain failure on the first post-merge unified run is recoverable via this skill but disruptive — better to land the schema change immediately before the daily per-chain cron so the per-chain side rolls forward before the unified consumer fires.

## Cross-references

- `nextgen_dbt/macros/config/gold_schema.sql` — schema source of truth
- `nextgen_dbt/macros/evm/gold_columns.sql` — projection-list lookup
- `nextgen_dbt/macros/evm/build_evm_union_all_sql.sql` — unified UNION ALL generator (EVM); per-VM siblings under `nextgen_dbt/macros/<vm>/` follow the same shape
- `nextgen_dbt/macros/config/evm_chains_config.sql` — chain enablement registry; per-VM siblings live alongside
- `nextgen_dbt/macros/chain_assignment.sql` — Bronze-side per-chain (artemis_chain_id, chain, vm_type) pinning
- `nextgen_dbt/macros/utils/require_string_list.sql` + `validate_chain_names.sql` — chain-list var validators
- `nextgen_dbt/macros/utils/get_lookback_days.sql` — lookback window resolution
- `nextgen_dbt/macros/incremental/build_chain_date_pred_filter.sql` — incremental DELETE predicate
- `nextgen_dbt/macros/snowflake/hooks/dynamic_warehouse_prehook.sql` — warehouse selection
- `nextgen_dbt/macros/snowflake/hooks/set_clustering_key.sql` — post-CTAS clustering registration
- `nextgen_dbt/macros/snowflake/hooks/update_metadata_recency.sql` — registry watermark advance
- `nextgen_dbt/models/registries/int_metadata_recency.sql` — registry schema invariant
- `nextgen_dbt/models/chains/evm/_all/fact_evm_<type>.sql` — unified EVM consumers (cited as canonical UNION-ALL consumer shape; other VMs have analogous `_all` consumers)
- Companion skill: `/reset-metadata-recency-chains` — canonical registry reset (use when the cascade also requires watermark resets, not for schema-drift alone)
- Worked example for this skill: `worked-example.md` in this directory
