# Phase 1: Fix dbt_project.yml Configuration + Remove Unused Macros

**PR Title:** `fix: correct dbt_project.yml config issues and remove unused macros`
**Risk Level:** Low
**Estimated Effort:** 30 minutes
**Files Modified:** 3 (1 edited, 2 deleted)

## Items Addressed
- TD-01: Duplicate Optimism entry in evm_chains
- TD-02: Missing Tempo chain in evm_chains
- TD-03: Optimism raw layer materialized as incremental
- TD-04: Unused macros (set_query_tag, set_warehouse_for_run)

## Dependencies
- **Depends on:** Nothing (first phase)
- **Blocks:** Phase 2, 3, 4 (they modify files that depend on correct config)

## Changes

### Change 1: Remove duplicate Optimism entry (dbt_project.yml) — ✅ COMPLETED

The `evm_chains` var contains two entries for `optimism`. The second entry (lines 363-365) is missing `enabled: true`, which means it shadows the first valid entry and could cause unpredictable behavior in the `build_evm_union_all_sql` macro that iterates over this list.

**Before** (lines 359-365):
```yaml
    - name: "optimism"
      model_ref: "gold_optimism"
      enabled: true
      fact_types: ["blocks", "events", "traces", "transactions"]
    - name: "optimism"
      model_ref: "gold_optimism"
      fact_types: ["blocks", "events", "traces", "transactions"]
```

**After** (lines 359-362):
```yaml
    - name: "optimism"
      model_ref: "gold_optimism"
      enabled: true
      fact_types: ["blocks", "events", "traces", "transactions"]
```

Delete lines 363-365 entirely (the second `- name: "optimism"` block).

---

### Change 2: Add Tempo chain to evm_chains (dbt_project.yml) — ✅ COMPLETED

Tempo has a full set of Goldsky models under `models/chains/evm/tempo/goldsky/` with raw, bronze, silver, and gold layers. The gold layer contains three models:
- `gold_tempo_blocks.sql`
- `gold_tempo_events.sql`
- `gold_tempo_transactions.sql`

There are **no traces** models for Tempo (no `gold_tempo_traces.sql`), so `fact_types` should be `["blocks", "events", "transactions"]`.

Tempo is missing from **two** places in `dbt_project.yml`:

#### Change 2a: Add Tempo model materialization config

Tempo needs a materialization block in the `models:` section under `chains: evm:`. Insert it immediately before the `# Optimism via Flipside` comment (before current line 198), following the same pattern as other Goldsky chains (Abstract, HyperEVM).

**Before** (lines 197-199):
```yaml
              +materialized: incremental
        # Optimism via Flipside
        optimism:
```

**After** (lines 197-214):
```yaml
              +materialized: incremental
        # Tempo via Goldsky
        tempo:
          goldsky:
            raw:
              +database: RAW
              +schema: TEMPO
              +materialized: view
            bronze:
              +database: BRONZE
              +schema: TEMPO
              +materialized: incremental
            silver:
              +database: SILVER
              +schema: TEMPO
              +materialized: incremental
            gold:
              +database: GOLD
              +schema: TEMPO
              +materialized: incremental
        # Optimism via Flipside
        optimism:
```

#### Change 2b: Add Tempo to evm_chains var

Add a Tempo entry to the `evm_chains` var list. Insert it after the (now-deduplicated) Optimism entry, before the `# Future chains` comment.

**Before** (after Optimism entry, lines 362-366 post-Change-1):
```yaml
      fact_types: ["blocks", "events", "traces", "transactions"]
    # Future chains: Uncomment to enable
```

**After**:
```yaml
      fact_types: ["blocks", "events", "traces", "transactions"]
    - name: "tempo"
      model_ref: "gold_tempo"
      enabled: true
      fact_types: ["blocks", "events", "transactions"]  # No traces for Tempo
    # Future chains: Uncomment to enable
```

---

### Change 3: Fix Optimism raw materialization (dbt_project.yml)

Every other chain's raw layer uses `+materialized: view`, but Optimism's raw layer is set to `incremental`. Raw models are simple pass-through views over `{{ source() }}` tables and should not be materialized as incremental tables.

**Before** (line 204):
```yaml
            raw:
              +database: RAW
              +schema: OPTIMISM
              +materialized: incremental
```

**After**:
```yaml
            raw:
              +database: RAW
              +schema: OPTIMISM
              +materialized: view
```

Change only the value on the `+materialized:` line from `incremental` to `view`. Note: line numbers will shift after Change 2a inserts the Tempo block above this section.

---

### Change 4: Delete unused macros

Both macros have zero references anywhere in the codebase outside of their own definition files and the tech debt audit document.

#### File 1: `macros/set_query_tag.sql`

Full contents (to confirm you are deleting the right file):
```sql
  {% macro set_query_tag() -%}
  {% set new_query_tag = model.name %}
  {% if new_query_tag %}
    {% set original_query_tag = get_current_query_tag() %}
    {{ log("Setting query_tag to '" ~ new_query_tag ~ "'. Will reset to '" ~ original_query_tag ~ "' after materialization.") }}
    {% do run_query("alter session set query_tag = '{}'".format(new_query_tag)) %}
    {{ return(original_query_tag)}}
  {% endif %}
  {{ return(none)}}
{% endmacro %}
```

**Action:** Delete file `macros/set_query_tag.sql`

#### File 2: `macros/helpers/set_warehouse_for_run.sql`

Full contents (to confirm you are deleting the right file):
```sql
{% macro set_warehouse_for_run(incremental_warehouse, full_refresh_warehouse) %}
    {#-
        Pre-hook to set warehouse based on run mode at RUNTIME (not parse-time).

        This avoids partial parsing cache issues with flags.FULL_REFRESH.

        Usage in model:
            {{ config(
                pre_hook="{{ set_warehouse_for_run('SMALL', 'XL') }}"
            ) }}
    -#}
    {% if flags.FULL_REFRESH %}
        USE WAREHOUSE {{ full_refresh_warehouse }};
    {% else %}
        USE WAREHOUSE {{ incremental_warehouse }};
    {% endif %}
{% endmacro %}
```

This macro was superseded by `dynamic_warehouse_prehook` (located at `macros/warehouse/dynamic_warehouse_prehook.sql`), which is actively used by 147 files across the project.

**Action:** Delete file `macros/helpers/set_warehouse_for_run.sql`

---

## Step-by-Step Implementation

All file paths are relative to `~/dbt/nextgen_dbt/`.

1. **Open `dbt_project.yml`** and make the following edits in order:

2. **Delete the duplicate Optimism entry** (Change 1):
   - Find the second `- name: "optimism"` block (current lines 363-365)
   - Delete those 3 lines entirely

3. **Add the Tempo materialization config** (Change 2a):
   - Find the comment `# Optimism via Flipside` (current line 198)
   - Insert the full Tempo block (15 lines of YAML + 1 comment line) immediately above it

4. **Add Tempo to `evm_chains` var** (Change 2b):
   - Find the comment `# Future chains: Uncomment to enable`
   - Insert 4 lines for the Tempo chain entry immediately above it

5. **Fix Optimism raw materialization** (Change 3):
   - Find `+materialized: incremental` under `optimism: flipside: raw:`
   - Change `incremental` to `view`

6. **Delete `macros/set_query_tag.sql`** (Change 4):
   ```bash
   git rm macros/set_query_tag.sql
   ```

7. **Delete `macros/helpers/set_warehouse_for_run.sql`** (Change 4):
   ```bash
   git rm macros/helpers/set_warehouse_for_run.sql
   ```

8. **Run verification checks** (see checklist below).

9. **Commit and push:**
   ```bash
   git add dbt_project.yml
   git commit -m "fix: correct dbt_project.yml config issues and remove unused macros"
   git push origin HEAD
   ```

---

## Verification Checklist

After making all changes, run these commands from `~/dbt/nextgen_dbt/`:

- [ ] `dbt parse` succeeds without errors (confirms YAML is valid and all model paths resolve)
- [ ] `dbt ls -s +fact_evm_blocks` output includes `tempo` models (confirms Tempo is wired into unified tables)
- [ ] `dbt ls -s +fact_evm_events` output includes `tempo` models
- [ ] `dbt ls -s +fact_evm_transactions` output includes `tempo` models
- [ ] `dbt ls -s +fact_evm_traces` output does NOT include `tempo` models (Tempo has no traces)
- [ ] `grep -r "set_query_tag" macros/` returns 0 results (confirms macro is deleted)
- [ ] `grep -r "set_warehouse_for_run" macros/` returns 0 results (confirms macro is deleted)
- [ ] `grep -c "optimism" dbt_project.yml` returns exactly 7 (1 in models config section x 5 lines + 1 in evm_chains name + 1 in evm_chains model_ref -- not a duplicate pair)
- [ ] Verify only ONE `- name: "optimism"` entry exists in `evm_chains`:
  ```bash
  grep '- name: "optimism"' dbt_project.yml | wc -l
  # Expected: 1
  ```
- [ ] Verify Tempo entry exists in `evm_chains`:
  ```bash
  grep '- name: "tempo"' dbt_project.yml | wc -l
  # Expected: 1
  ```
- [ ] Verify Optimism raw materialization is `view`:
  ```bash
  # Visually inspect the optimism: flipside: raw: block and confirm +materialized: view
  ```

---

## What NOT To Do

- Do NOT delete `macros/incremental/build_chain_date_cte_filter.sql` -- it is used by `macros/combine_chains/build_evm_union_all_sql.sql` and the `test_incremental_pred_cte_buffer_parity` test macro (13 total references)
- Do NOT delete `macros/incremental/build_chain_date_pred_filter.sql` -- it is used by the 4 unified fact models (`fact_evm_blocks`, `fact_evm_events`, `fact_evm_traces`, `fact_evm_transactions`) and has 15 total references
- Do NOT delete `macros/warehouse/dynamic_warehouse_prehook.sql` -- it is the active replacement for `set_warehouse_for_run` and is referenced by 147 files
- Do NOT modify any model SQL files in this phase -- this PR is config-only
- Do NOT run `dbt run` with `--target prod` -- all verification should use `dbt parse` and `dbt ls` only
- Do NOT reorder existing entries in the `evm_chains` list (other than removing the duplicate) -- downstream behavior may depend on iteration order
- Do NOT add `traces` to Tempo's `fact_types` -- there are no trace models for Tempo (`models/chains/evm/tempo/goldsky/` contains no `*_traces.sql` files at any layer)
- Do NOT create a Tempo model materialization block with `+materialized: incremental` for the raw layer -- raw layers must always be `view`
