---
name: cascade-refresh-stale-chain
description: "Use when a unified `fact_evm_*` (or any per-VM `_all` consumer) fails with `invalid number of result columns for set operator input branches` and the branch with the wrong column count maps to a specific chain. Diagnoses the cause as gold-schema drift between per-chain Gold tables/views and the macro that generates the unified UNION ALL, and walks through a surgical per-chain re-materialization that restores schema alignment without rebuilding the unified table."
---

# Cascade Refresh — Stale Chain

The unified cross-chain fact tables (`GOLD.<VM>.FACT_TRANSACTIONS`, `FACT_BLOCKS`, `FACT_EVENTS`, `FACT_TRACES`) are built by macro-generated UNION ALL over per-chain Gold tables/views (`GOLD.<CHAIN>.FACT_TRANSACTIONS`, …). Snowflake requires every branch of a UNION ALL to project the same column count. When the macro that defines the unified column set (`gold_columns` / `gold_schema`) is widened and the per-chain side is not re-materialized in lockstep, the cross-chain UNION ALL fails compile with a column-count error and the chain whose per-chain physical object is stuck on the old schema is the offending branch.

This skill is the recovery runbook for that class of failure. It is also the operational checklist to run *before* widening `gold_schema()` — confirm every active chain has a Dagster-scheduled job that will roll its per-chain Gold object forward, so the schema change lands cleanly.

**Persona:** Pipeline engineer or data engineer triaging a failed cross-chain unified `dbt build`. Surgical, one chain at a time, snowflake-side verification before and after.

## Guardrails — MUST / DO NOT (read before running)

These rules bound the blast radius of a cascade recovery to the failing chain's per-chain stack. They are non-negotiable. A recovery that violates these rules will likely cost 10–100× more in warehouse compute than the underlying bug warrants, and may rebuild cross-chain data that was never broken.

### Pre-flight — verify gates BEFORE any `--full-refresh`

Before running any `--full-refresh` invocation in cascade recovery, confirm the unified-consumer full-refresh gate is still `false` in the deployed config:

```bash
grep "allow_full_refresh_evm_unified" nextgen_dbt/dbt_project.yml
grep "allow_full_refresh_evm_unified" nextgen_dbt/models/chains/evm/_all/*.sql
```

Expected: every site references `var('allow_full_refresh_evm_unified', false)` with no override flip elsewhere. If the gate has been set to `true` anywhere (var-flip, run-time CLI override, or an accidental edit to a model config), STOP and investigate — an accidental flip means a `--full-refresh` invocation that includes the unified consumers (even unintentionally via `<model>+` downstream propagation; see DO NOT #5 below) will cross the gate and trigger the cross-chain rebuild this skill exists to prevent. Same check applies to any per-VM analogue (`allow_full_refresh_<vm>_unified`) for non-EVM cascades.

### MUST

1. **MUST `--full-refresh` ONLY the stale chain's per-chain medallion stack** — `raw_<chain>_*`, `bronze_<chain>_*`, `silver_<chain>_*`, `gold_<chain>_*`. Always pass an explicit chain-scoped `--select` (e.g., `--select gold_<chain>_blocks gold_<chain>_events gold_<chain>_transactions` or `--select group:<chain>` when the entire per-chain stack needs to roll forward). NEVER use a bare `--select group:metrics_evm` or `--select group:quality_hub` or unscoped `--select tag:evm_facts` in a cascade recovery — those selectors cross chains and trigger cross-chain rebuilds the recovery does not need.

2. **MUST clean downstream layers via surgical DDL `DELETE` + incremental dbt** — for each downstream physical table that holds the stale chain's rows (the unified cross-chain `fact_<vm>_*` tables, metrics cubes under `metrics_evm` and per-VM siblings, comparison views' underlying materializations, SSOT tables, plus any per-deployment registry / inventory tables holding per-chain rows surfaced during the Step 2 enumeration), issue the DELETE with the canonical chain-predicate shape:

    ```sql
    -- Concrete example (unified EVM transactions):
    DELETE FROM GOLD.EVM.fact_transactions WHERE LOWER(chain) = '<chain>';

    -- General shape — apply per target table, always with full FQN:
    DELETE FROM <database>.<schema>.<table> WHERE LOWER(chain) = '<chain>';
    ```

    Use the table's real FQN — `<fqn>` is a placeholder for documentation only; do not paste it into a Snowflake session literally. The enumeration step in *Step 2: Enumerate the DELETE list* gathers the FQN list; ratify each FQN with the operator before any DELETE fires.

    Then run the consuming model with `dbt run --select <model>` (NO `--full-refresh`, and NO downstream graph operator — see DO NOT #5). The DELETE re-loaders are wired in by `build_chain_date_pred_filter` on the unified consumers, and analogous chain-presence detection runs in `build_evm_union_all_sql` and `apply_metrics_chain_presence_detection` (per `nextgen_dbt/CLAUDE.md` "Auto-backfill on chain rollout"). The next incremental will detect the chain has zero rows in the target, treat it as new, and full-load its history into the now-empty partition. Other chains' partitions are untouched.

3. **MUST document any downstream layer where auto-detect does NOT pick up the stale chain end-to-end** as a "process to dial in" note in the recovery write-up + open a follow-up issue against the relevant repo so the gap closes for the next recovery. The gap itself is informative — auto-detect is supposed to work; a layer where it doesn't is a defect in the detection wiring at that layer, not a license to escalate the recovery's blast radius.

4. **MUST direct-check before every destructive action.** Before any `--full-refresh`, `DELETE`, `UPDATE`, or `dbt run` invocation in the recovery, run direct snowsql / `dbt show` queries against the actual data to confirm the expected stale-state matches reality. Do NOT proceed on assumption (e.g., "the Gold view will refresh because the orchestration job now exists"; "Bronze is fresh because the per-chain Dagster job ran today"). Do NOT skip Diagnostic procedure steps even if the chain's failure shape seems obvious from the error message. ALL findings — including "everything looks healthy, no recovery action needed" — must surface to the operator with direct-check evidence before the next destructive step. The per-step ratify gates exist FOR THIS REASON: each gate must present direct-check evidence, not a derived assumption. A cascade-recovery dispatch that fires without direct-check evidence at every gate is operating on faith — and the things faith misses (Layer 2 ingestion gaps masquerading as Layer 3 staleness; per-chain tables that look fresh by `last_altered` but are actually partial; consumer watermarks that imply rollover happened but didn't) are exactly the things that turn a recovery into a corruption.

### DO NOT

1. **DO NOT `--full-refresh` the `metrics_evm` group as part of cascade recovery.** Metrics cubes are configured against the EVM burst warehouses (`NEXTGEN_EVM_4XL` and equivalent per-VM tiers); a group-scope full-refresh rebuilds billions of rows of per-chain aggregations that the surgical-DELETE + incremental path resolves in near-zero time. Cost and blast radius are disproportionate to the bug being fixed.

2. **DO NOT `--full-refresh` the `quality_hub` group as part of cascade recovery.** Quality-hub consumes the metrics cubes and rebuilds its own large materializations on full-refresh. Surgical DELETE + incremental at the upstream layers flows through naturally without rebuilding any cross-chain artifact.

3. **DO NOT `--full-refresh` the unified cross-chain fact tables** (`fact_evm_blocks`, `fact_evm_events`, `fact_evm_traces`, `fact_evm_transactions` and their per-VM siblings). This is already gated by `allow_full_refresh_evm_unified` (default `false`); cascade recovery is not a valid reason to set it `true`. The DELETE + incremental path covers the recovery without crossing the gate. Confirm the gate state via the *Pre-flight* check above before any `--full-refresh` fires.

4. **DO NOT reach for `--full-refresh` as the escape valve when auto-detect appears to misbehave at a downstream layer.** The correct response is: diagnose the auto-detect mechanism at the failing layer, capture the gap per MUST #3, restore that layer with the minimum surgical action (often another targeted DELETE), and open a follow-up issue against the layer's owning code. A schema-drift recovery that escalates into a multi-layer full-refresh sweep is the exact failure mode this skill exists to prevent.

5. **DO NOT use the dbt downstream graph-selector operator (`<model>+`) in any cascade-recovery `dbt run --select` invocation.** Only run explicit, directly-named models.

    **GOOD:** `dbt run --select fact_evm_transactions fact_evm_blocks fact_evm_events --target prod`
    **BAD:**  `dbt run --select fact_evm_transactions+ --target prod`

    The right-side `+` propagates the run through every downstream model in the graph — sweeping in metrics_evm cubes + quality_hub views that the guardrails above forbid touching during cascade recovery. Even without `--full-refresh`, downstream propagation triggers incremental MERGE behavior on layers the recovery is supposed to leave untouched (surgical DELETE + incremental at the upstream layer is the documented path, per MUST #2 — `<model>+` defeats that by re-running the downstream layer with its own staged delta, on top of the auto-detect that's already going to fire on the next scheduled cadence).

    Same rule applies to the upstream-side `+<model>` operator: only use it for upstream-needed-to-fire models the cascade recovery explicitly requires (rare; the per-chain medallion stack is already named explicitly per MUST #1). When in doubt, list every model name on the `--select` line by hand.

### Why these rules — cost asymmetry

| Action | Scope | Compute | Wall-time |
|---|---|---|---|
| Per-chain Gold view refresh (`gold_<chain>_<fact_type>`) | One chain, one fact type, view DDL only | Trivial (metadata) | Seconds |
| Per-chain medallion full-refresh (`group:<chain>` with `--full-refresh`) | One chain, RAW → Gold | Bounded to chain warehouse (e.g., `NEXTGEN_<CHAIN>_*`) | Minutes to low single-digit hours, chain-size-dependent |
| Surgical `DELETE WHERE chain = '<chain>'` on a downstream table | One chain's partition on one table | Metadata + partition prune, near-instant | Seconds |
| Incremental re-load of the missing chain via auto-detect (`dbt run --select <consumer>`) | One chain's partition reloaded, other chains untouched | Bounded to the missing chain | Tens of minutes to a few hours |
| **`--full-refresh fact_<vm>_<fact_type>`** (forbidden) | Every active chain's history rewritten across the UNION | Cross-chain `NEXTGEN_<VM>_LARGE`/`2XL`/`3XL` burst | Multi-hour, multi-TB scan |
| **`--full-refresh group:metrics_evm`** (forbidden) | Entire metrics-mart, every cube, every chain | `NEXTGEN_EVM_4XL` and analogous per-VM burst | Multi-hour aggregation rebuild |
| **`--full-refresh group:quality_hub`** (forbidden) | Quality-hub fan-out across every metrics cube and chain | Compounds metrics-mart cost | Multi-hour rebuild on top of metrics rebuild |

The recovery should never be more expensive than fixing the bug warrants. The MUST rules size each action to the actual broken surface; the DO NOT rules prevent the recovery from sliding into a "rebuild everything to be safe" pattern that is operationally and financially catastrophic.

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

## Recovery procedure — two-phase recipe

The canonical cascade-recovery shape: **ONE cleanout DDL** → **ONE chain-scoped dbt run** → **audit**. Don't serialize layer-by-layer; let the dbt graph handle propagation via the chain-presence detection that already lives in `build_evm_union_all_sql` + `apply_metrics_chain_presence_detection`. The two-phase shape is the simplification ratified after the STABLE cascade-refresh on 2026-05-25 (see `worked-example.md`).

Placeholders:

- `<chain>` = lowercase chain slug as it appears in `evm_chains_config()` (e.g., `stable`, `tron`, `kaia`).
- `<CHAIN_UPPER>` = uppercase chain slug, used as the Snowflake schema name (e.g., `STABLE`, `TRON`, `KAIA`).
- `<vm>` = `evm`, `svm`, `movevm`, `nearvm`, `tvm`, `xrpl`, `cosmos` (matches the `chains/<vm>/<chain>/` directory).
- `<fact_type>` = one of `blocks`, `events`, `traces`, `transactions` (or other types declared in `gold_schema()[<vm>]`).

### Phase 1 — Coherent cleanout DDL (single ratify gate)

Enumerate every BASE TABLE downstream of the stale chain that holds rows scoped to that chain. Compose one SQL block. Surface for per-statement ratify per repo CLAUDE.md Snowflake guardrails BEFORE firing.

**Sub-step 1a — Per-chain mat-if-needed.** Read `materialized=` on each `gold_<chain>_<fact_type>.sql`:

- `materialized="view"` — recovery is a cheap CREATE OR REPLACE VIEW via a one-shot `dbt run --select gold_<chain>_blocks gold_<chain>_events gold_<chain>_transactions --target prod`. Re-resolves `gold_columns(<vm>, <fact_type>)` against the current `gold_schema()`.
- `materialized="incremental"` with `on_schema_change="append_new_columns"` — a normal incremental run picks up new columns; no separate mat needed (Phase 2 handles).
- `materialized="incremental"` (no `on_schema_change`) or `materialized="table"` — needs `--full-refresh` to roll the schema. Check the model's `full_refresh=var('allow_full_refresh_*', false)` gate. Confirm `Pre-flight` rule above + MUST #4 direct-check before firing.

Typically the EVM thin-Gold path is view-materialized, so Sub-step 1a is a fast one-shot; SVM / MoveVM / NearVM / TVM / XRPL / Cosmos vary — check per-chain.

**MUST #4 applies even for view-only one-shots.** The STABLE failure mode that forged MUST #4 ("the Gold view will refresh because the orchestration job now exists") was exactly a Sub-step 1a-style action — direct-check `last_altered` + column count via `GOLD.INFORMATION_SCHEMA.TABLES` + `GOLD.INFORMATION_SCHEMA.COLUMNS` against the current `gold_schema()` emit, and surface findings for ratify before firing the one-shot. Cheap-to-execute is not cheap-to-skip-the-check.

**Sub-step 1b — Enumerate downstream BASE TABLES with stale-chain rows.** Direct-check via:

```sql
WITH chain_cols AS (
  SELECT table_catalog, table_schema, table_name FROM CORE.INFORMATION_SCHEMA.COLUMNS WHERE column_name='CHAIN'
  UNION ALL SELECT table_catalog, table_schema, table_name FROM GOLD.INFORMATION_SCHEMA.COLUMNS WHERE column_name='CHAIN'
  UNION ALL SELECT table_catalog, table_schema, table_name FROM METRICS.INFORMATION_SCHEMA.COLUMNS WHERE column_name='CHAIN'
), base_tables AS (
  SELECT table_catalog, table_schema, table_name FROM CORE.INFORMATION_SCHEMA.TABLES WHERE table_type='BASE TABLE'
  UNION ALL SELECT table_catalog, table_schema, table_name FROM GOLD.INFORMATION_SCHEMA.TABLES WHERE table_type='BASE TABLE'
  UNION ALL SELECT table_catalog, table_schema, table_name FROM METRICS.INFORMATION_SCHEMA.TABLES WHERE table_type='BASE TABLE'
)
SELECT bt.table_catalog || '.' || bt.table_schema || '.' || bt.table_name AS fqn
FROM base_tables bt JOIN chain_cols cc USING (table_catalog, table_schema, table_name)
-- Substitute <CHAIN_UPPER> with the stale chain's actual schema name before running
-- (e.g., 'STABLE', 'TRON', 'KAIA'). Leaving the literal placeholder means the
-- per-chain schema gets included in the enumeration → spurious DELETE candidates
-- against the chain's own per-chain tables, which the cleanout pass should leave alone.
WHERE bt.table_schema NOT IN ('<CHAIN_UPPER>','INFORMATION_SCHEMA','PUBLIC')
ORDER BY 1;
```

Then probe each candidate for stale-chain row presence. The cleanout deletes all-time for the chain, so the probe only needs to know "are there rows here?" — use `EXISTS` rather than `COUNT(*)` to avoid scanning 50B+ row unified tables for an answer that doesn't depend on the count:

```sql
SELECT '<fqn>' AS fqn,
       EXISTS(SELECT 1 FROM <fqn> WHERE LOWER(chain) = '<chain>') AS has_stale_rows
UNION ALL ...
```

If you genuinely want the count for the ratify-pass surface (operator wants to see "20.5M rows will be deleted" not "stale rows exist"), keep `COUNT(*)` but expect minutes-per-probe on unified `fact_<vm>_*` and decoded_events tables. Tradeoff is operator-visible; `EXISTS` is the default; switch to count only when surface clarity outweighs probe cost.

Only tables with `has_stale_rows = TRUE` enter the cleanout list. Document tables with `FALSE` as informational ("metrics_evm cubes already empty for stable — gated by metrics_enabled_chains") — they're not deviations.

**Sub-step 1c — Compose the cleanout DDL block.** One DELETE per downstream table + one UPDATE for the registry:

```sql
-- Concrete example shape (substitute YOUR chain + YOUR FQN list):
DELETE FROM GOLD.EVM.FACT_BLOCKS        WHERE LOWER(chain) = '<chain>';
DELETE FROM GOLD.EVM.FACT_EVENTS        WHERE LOWER(chain) = '<chain>';
DELETE FROM GOLD.EVM.DECODED_EVENTS     WHERE LOWER(chain) = '<chain>';
DELETE FROM GOLD.EVM.TOKEN_TRANSFERS    WHERE LOWER(chain) = '<chain>';
DELETE FROM GOLD.EVM.FACT_TRANSACTIONS  WHERE LOWER(chain) = '<chain>';
DELETE FROM GOLD.EVM.ADDRESS_BALANCES   WHERE LOWER(chain) = '<chain>';
DELETE FROM GOLD.EVM.EOA_ADDRESSES      WHERE LOWER(chain) = '<chain>';
-- ... per the enumeration in Sub-step 1b — every BASE TABLE with stale rows.

-- Registry reset to epoch — see Sub-step 1d below for shape rationale.
UPDATE CORE.REGISTRY.METADATA_RECENCY
  SET synced_through_ts = '1970-01-01'::timestamp_ntz,
      last_synced_at    = current_timestamp::timestamp_ntz
  WHERE LOWER(chain) = '<chain>';
```

Surface the FULL list (DELETEs + UPDATE with row counts) for per-statement ratify. Do NOT execute until ratified.

**Sub-step 1d — Registry reset shape (cascade-recovery-specific).** The registry UPDATE is part of Phase 1. Use this exact shape:

```sql
UPDATE CORE.REGISTRY.METADATA_RECENCY
  SET synced_through_ts = '1970-01-01'::timestamp_ntz,    -- epoch sentinel → post-hook epoch-branch fires
      last_synced_at    = current_timestamp::timestamp_ntz -- records the reset event for audit trail
  WHERE LOWER(chain) = '<chain>';
```

Both columns are SET (not NULL — the registry's `last_synced_at IS NEVER NULL` schema invariant is enforced by the `not_null` test). `synced_through_ts = '1970-01-01'` triggers the post-hook's "always advance new/epoch chains" branch (`update_metadata_recency.sql:104`) on the next consumer run; the chain is treated as new and full-loaded via Phase 2's `fully_backfill_chains` widening. `last_synced_at = current_timestamp` preserves the (`dimension_name`, `consumer_model`, `chain`) row + records the reset event for audit (operator can later inspect when this reset fired).

**This shape is cascade-recovery-specific** and differs from the canonical `reset_metadata_recency` macro at `nextgen_dbt/macros/registries/reset_metadata_recency.sql` (which writes BOTH columns to epoch). Both forms are valid; the cascade-recovery variant preserves the audit timestamp. Do NOT use a `DELETE FROM CORE.REGISTRY.METADATA_RECENCY` — the row needs to survive to drive re-pull on the next consumer run.

**This is the single authorized exception to the general prohibition on handcrafted writes to `CORE.REGISTRY.METADATA_RECENCY`.** Outside cascade recovery, route to the `reset_metadata_recency` macro (utility doc at `.claude/skills/onboard-nextgen-chain/utility-reset-metadata-recency-chains.md` — consolidated under the onboarding skill post Peter's refactor). The cascade-recovery inline UPDATE is permitted here because (a) it's part of a coherent multi-statement Phase 1 DDL block that gets per-statement ratify and (b) the `last_synced_at = current_timestamp` audit-trail divergence from the canonical macro is the load-bearing rationale for not just calling the macro.

### Phase 2 — Single chain-scoped dbt run

After Phase 1 ratify + execute, compose a single `dbt run` that re-propagates the stale chain end-to-end. The `fully_backfill_chains=['<chain>']` var widens the per-chain CTE staging AND the `build_chain_date_pred_filter` DELETE predicate to all-time for the stale chain; other chains stay on the standard lookback window.

```bash
cd nextgen_dbt && dbt run --target prod \
  --select group:<chain> \
           fact_<vm>_blocks fact_<vm>_events fact_<vm>_traces fact_<vm>_transactions \
           fact_<vm>_decoded_events fact_<vm>_token_transfers fact_<vm>_address_balances \
           eoa_addresses \
  --vars '{"fully_backfill_chains": ["<chain>"]}'
```

Selectors:

- `group:<chain>` — per the Pre-flight gate + MUST #1, this expands to the chain's RAW / Bronze / Silver / Gold layer (typical: 10 models for a 3-fact-type EVM chain with Silver enabled only for events). **Convention not enforced by the framework** — relies on every per-chain model declaring `group="<chain>"` in its config + the dbt_project.yml `<chain>: +group: <chain>` block. **MUST verify selector expansion via `dbt ls --select group:<chain>` BEFORE firing Phase 2** — an empty or misconfigured group selector silently drops models from the run (dbt does NOT error on `group:<unknown>`; it resolves to zero nodes and the dbt run executes with whatever remains, as if the group selector was never passed). The recovery would then complete without re-materializing the per-chain stack at all, leaving the cascade incomplete and the failure undiagnosed until the next unified-consumer run. Confirmed for stable (commit verifies both ends). If `dbt ls` returns empty or fewer models than expected, fall back to explicit per-model `--select raw_<chain>_blocks bronze_<chain>_blocks ... gold_<chain>_blocks ...` listing every model name by hand.
- Explicit unified `fact_<vm>_*` model names — the 4 all-layer fact tables. These are NOT in the chain's group; list each by name. NEVER `<model>+` (MUST DO NOT #5) — downstream propagation forbidden. **Omit `fact_<vm>_traces` if traces is not in the chain's `enabled_facts`** (per `evm_chains_config()`; for EVM today, only Ethereum + Linea have traces enabled).
- Explicit EVM core consumer model names — `fact_<vm>_decoded_events`, `fact_<vm>_token_transfers`, `fact_<vm>_address_balances`. Same rule — explicit names, no `+` operator. Omit `fact_<vm>_native_transfers` if the chain isn't in `native_transfers_enabled_chains()`.
- `eoa_addresses` (no `fact_` prefix; lives at `nextgen_dbt/models/core/evm/eoa_addresses.sql`) — included because the Phase 1 cleanout deletes its stale-chain rows. Without it in Phase 2, the chain has zero `eoa_addresses` rows until the next scheduled cadence — partial-state window. If you choose to omit, explicitly document the partial-state window in the recovery write-up.
- Omit `metrics_evm` cubes + `quality_hub` views (DO NOT #1 + #2) — they're typically already empty for the stale chain (gated by `metrics_enabled_chains()`) and don't need explicit re-run.

Surface the exact `--select` line for ratify before firing.

Sometimes one or more model names in the `--select` returns `does not match any enabled nodes` at parse time (model was disabled / removed / renamed). dbt drops the selector silently and continues with the matched ones. Capture as a "process to dial in" note per MUST #3 + file a follow-up issue (orphan model / orphan table reconciliation).

### Phase 3 — Audit + forward-compatibility

**Audit.** Required once `/audit-query-execution` lands on main (companion PR #5175). When available, invoke `/audit-query-execution` against the operation. Provide the intent spec (Phase 1 DDL statements + Phase 2 `dbt_invocation` + UTC time window + Snowflake user + optional `expected_warehouses` / `expected_table_fqns` / `expected_chain_scope` / `row_count_tolerance_pct`). Verdict must be `NONE` before declaring cascade complete. Anything else (`SCOPE_LEAK`, `WAREHOUSE_DRIFT`, `MISSING_STATEMENT`, `COMPILED_SQL_DRIFT`) flags follow-up. The audit is cheap (~25 min for a 6h cascade — see `/audit-query-execution`'s `worked-example.md` for the canonical example). Until that skill lands, follow the principles in `nextgen_dbt/models/core/evm/CLAUDE.md` "Validation Ethos" + "Validation Workflow" sections (~L93-180) manually — same 3-evidence-source cross-reference (intent ↔ compiled SQL ↔ QUERY_HISTORY), just without the recipe-style template.

**Forward-compatibility.** If the Diagnostic Step 5 orchestration-gap check showed the chain has no `daily_nextgen_<chain>_job` in `chain_jobs.py`, this recovery will recur on the next `gold_schema()` widening. Add the job in a companion `gokustats-back-end` PR mirroring the per-chain pattern at `artemis_dagster/jobs/nextgen_transform_jobs/chain_jobs.py`:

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

**Layer 2 / external gaps.** If `/audit-query-execution` surfaces an upstream data-incompleteness gap (e.g., RAW table has missing dates because Goldsky / Snowpipe / chain-RPC didn't ingest), file a follow-up issue against the owning repo (typically `gokustats-back-end`). The cascade-refresh fixes Layer 3 (transformation) faithfully — Layer 2 (ingestion) gaps stay gaps until the source backfills. Document explicitly in the recovery write-up.

## DDL pattern reference — surgical DELETE vs full-refresh

The unified cross-chain tables (`GOLD.<VM>.FACT_*`) are 50B+ row materializations clustered on `(artemis_chain_id, block_date)` via `set_clustering_key` post-hook. A `--full-refresh` on the unified consumer drops and rebuilds across every active chain — multi-hour, blast-radius spans the entire VM family. It is almost never the right answer for a single-chain drift; the two-phase recipe above (Phase 1 DELETE + Phase 2 chain-scoped run) is the canonical replacement.

When the per-chain Gold side itself was corrupted (not merely stale-on-schema), the surgical DELETE pattern still applies but Phase 1 must include the per-chain mat (`--full-refresh` on the per-chain stack, MUST #1):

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

> **NOTE — the canonical "do not do" list lives in the *Guardrails* section above.** Rules MUST #1 (chain-scoped `--select` only), MUST #4 (direct-check before every destructive action), DO NOT #1–4 (no group-scope full-refresh on `metrics_evm` / `quality_hub` / unified `fact_*`, no full-refresh as escape valve), and DO NOT #5 (no downstream `<model>+` operator) are the canonical statements. The bullets below cover more granular pattern-level don'ts that complement — not replace — the Guardrails.

- **Handcraft an `ALTER TABLE GOLD.<CHAIN>.FACT_<FACT_TYPE> ADD COLUMN …` to backfill the missing column.** Side-steps the dbt model, leaves the model's emitted SQL out of sync with the physical schema on the next normal run. Re-materialize the model and let dbt own the DDL.
- **Re-edit `gold_schema()` to remove the new column and "unwiden" the schema.** Reverts the change rather than completing the rollover. Investigate which chain is stale; recover that chain.
- **Skip Step 5 of *Diagnostic* (orchestration-gap check).** Per-chain re-materialization is a one-time unblock if the chain has no scheduled job — the failure recurs on the next gold-schema widening. Always open the companion `gokustats-back-end` PR.
- **Disable the chain in `evm_chains_config()` to drop it from the UNION.** Hides the chain from cross-chain views and breaks any downstream that expects coverage. Disabling is only correct when the chain is genuinely deprecated, ratified by the operator who owns the chain.
- **Declare the cascade complete without invoking `/audit-query-execution`.** Phase 3 audit is non-optional. A cascade that didn't pass audit-verdict `NONE` has unconfirmed predicate scope — the deviation might be benign (concurrent activity, drift within tolerance) or might be a silent corruption.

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
- Canonical registry-reset macro: `nextgen_dbt/macros/registries/reset_metadata_recency.sql` (writes BOTH columns to epoch). Utility doc at `.claude/skills/onboard-nextgen-chain/utility-reset-metadata-recency-chains.md` (consolidated under the onboarding skill, post Peter's consolidation refactor — no longer a standalone slash-command skill at `.claude/skills/` root). The cascade-recovery-specific UPDATE shape in Phase 1 Sub-step 1d differs (`last_synced_at = current_timestamp` for audit-trail preservation); use the canonical macro for non-cascade registry resets, this skill's inline UPDATE for the cascade-recovery case.
- Companion skill: `/audit-query-execution` — post-execution byte-perfect audit. **Required as Phase 3 of every cascade-recovery invocation once it lands on main (companion PR #5175).** Verdict must be `NONE` before declaring the cascade complete. Catches scope leaks, warehouse drift, missing statements, compiled-SQL drift. See `/audit-query-execution`'s `worked-example.md` for the STABLE cascade audit (the canonical example).
- Worked example for this skill: `worked-example.md` in this directory
