# Phase 5: RAW Layer Materialization + Optimism Warehouse Config

**PR Title:** `fix: standardize RAW layer materialization and Optimism warehouse config`
**Risk:** Medium | **Effort:** Medium | **Files Modified:** ~45

**Items Addressed:** TD-06 (RAW layer materialization), TD-13 (Optimism warehouse config)

---

## Context

Two independent config standardization issues that share a common theme: models running with heavier infrastructure than necessary.

1. **TD-06** -- Thirteen chains configure their RAW layer as `+materialized: incremental` in `dbt_project.yml`, but the RAW layer architecture calls for stateless pass-through (type casting + incremental date filtering only). For Flipside-sourced chains (Ethereum, Arbitrum, Optimism) the RAW models are simple `SELECT ... FROM source WHERE date_filter` with explicit column casts. For Goldsky-sourced chains the RAW models extract from `parquet_raw` JSON, cast types, and apply a date filter with optional dedup via `QUALIFY ROW_NUMBER()`. Neither pattern stores meaningful state -- the `incremental` materialization creates unnecessary Snowflake tables that duplicate the source data, increasing storage cost and adding merge overhead on every run.

2. **TD-13** -- All 30 Optimism model files (RAW through Gold, including 4 genesis transfer models) reference `NEXT_GEN_XL` as the warehouse, and the `dynamic_warehouse_prehook` passes the same value for both arguments (`'NEXT_GEN_XL', 'NEXT_GEN_XL'`). This defeats the prehook's purpose of choosing a smaller warehouse for incremental runs and a larger one for full-refresh. Every other chain uses the pattern `NEXTGEN_<CHAIN>_SMALL` / `NEXTGEN_<CHAIN>_XL`.

---

## TD-06: RAW Layer Materialization

### Current State (dbt_project.yml)

Chains using `+materialized: incremental` for their RAW layer:

| Chain | Provider | dbt_project.yml Line | RAW Materialization |
|-------|----------|---------------------|---------------------|
| arbitrum | Flipside | ~204 | `incremental` |
| optimism | Flipside | ~284 | `incremental` |
| gnosis (disabled) | Flipside | ~419 | `incremental` |
| story | Goldsky | ~322 | `incremental` |
| unichain | Goldsky | ~342 | `incremental` |
| ink | Goldsky | ~360 | `incremental` |
| codex | Goldsky | ~379 | `incremental` |

Chains already using `+materialized: view` (correct):

| Chain | Provider | Status |
|-------|----------|--------|
| ethereum | Flipside | `view` |
| kaia | Dune | `view` |
| abstract | Goldsky | `view` |
| hyperevm | Goldsky | `view` |
| soneium | Goldsky | `view` |
| celo | Goldsky | `view` |
| sei | Dune | `view` |
| monad | Dune | `view` |
| tempo | Goldsky | `view` |
| berachain (disabled) | Goldsky | `view` |
| linea (disabled) | Goldsky | `view` |

### Key Consideration: Goldsky RAW Models Need Incremental

Goldsky RAW models are **not** simple pass-throughs. They:

1. Extract fields from `parquet_raw` VARIANT column with type casting
2. Apply `build_date_cte_filter` for date filtering
3. Use `QUALIFY ROW_NUMBER() OVER (PARTITION BY ... ORDER BY ...)` to deduplicate

The `QUALIFY` dedup clause means these models **cannot be views** -- a view would re-execute the dedup on every downstream read, which is expensive for parquet sources with millions of rows. The dedup needs to happen once and the result stored.

Additionally, the RAW models' SQL files contain `{{ config(materialized="incremental", ...) }}` with full incremental config (unique_key, incremental_strategy, incremental_predicates, merge_exclude_columns). The `dbt_project.yml` setting would need to override these per-file configs for the change to take effect.

**Decision: Only change Flipside and Dune RAW layers to `view`.**

Goldsky chains should remain `incremental` because their RAW models perform deduplication that must materialize results. Flipside and Dune sources are pre-deduplicated by the provider, so their RAW models are true pass-throughs suitable for views.

### Affected Chains (Flipside/Dune only)

| Chain | Provider | Current | Target | Action |
|-------|----------|---------|--------|--------|
| arbitrum | Flipside | `incremental` | `view` | Change in dbt_project.yml |
| optimism | Flipside | `incremental` | `view` | Change in dbt_project.yml |
| gnosis (disabled) | Flipside | `incremental` | `view` | Change in dbt_project.yml |

### Per-File Config Override Audit

For each Flipside RAW model, the SQL file contains an explicit `{{ config(materialized="incremental", ...) }}` block. When we change `dbt_project.yml` to `view`, the per-file config takes precedence in dbt. Therefore, we must **also remove the incremental config from each RAW .sql file** for the change to take effect.

**Arbitrum RAW files to update (4 files):**
- `models/chains/evm/arbitrum/flipside/raw/raw_arbitrum_blocks.sql`
- `models/chains/evm/arbitrum/flipside/raw/raw_arbitrum_events.sql`
- `models/chains/evm/arbitrum/flipside/raw/raw_arbitrum_traces.sql`
- `models/chains/evm/arbitrum/flipside/raw/raw_arbitrum_transactions.sql`

**Optimism RAW files to update (4 core + 4 genesis = 8 files):**
- `models/chains/evm/optimism/flipside/raw/raw_optimism_blocks.sql`
- `models/chains/evm/optimism/flipside/raw/raw_optimism_events.sql`
- `models/chains/evm/optimism/flipside/raw/raw_optimism_traces.sql`
- `models/chains/evm/optimism/flipside/raw/raw_optimism_transactions.sql`
- `models/chains/evm/optimism/flipside/raw/raw_optimism_genesis_dai_transfers.sql`
- `models/chains/evm/optimism/flipside/raw/raw_optimism_genesis_susd_transfers.sql`
- `models/chains/evm/optimism/flipside/raw/raw_optimism_genesis_usdce_transfers.sql`
- `models/chains/evm/optimism/flipside/raw/raw_optimism_genesis_usdt_transfers.sql`

**Gnosis RAW files to update (disabled, 4 files):**
- `models/chains/evm/gnosis/flipside/raw/raw_gnosis_blocks.sql`
- `models/chains/evm/gnosis/flipside/raw/raw_gnosis_events.sql`
- `models/chains/evm/gnosis/flipside/raw/raw_gnosis_traces.sql`
- `models/chains/evm/gnosis/flipside/raw/raw_gnosis_transactions.sql`

**Note:** Ethereum RAW already uses `view` in dbt_project.yml but the SQL files still contain `{{ config(materialized="incremental", ...) }}`. Verify whether Ethereum RAW files also need to be cleaned up for consistency (the per-file config would currently override the dbt_project.yml view setting).

### Per-File Config Change Pattern

For each Flipside RAW .sql file, transform the config block from:

```sql
{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_blocks",
    materialized="incremental",
    unique_key=["block_number"],
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_timestamp')
    ],
    merge_exclude_columns=["block_number", "ingested_at"],
    snowflake_warehouse='NEXT_GEN_XL',
    pre_hook=[dynamic_warehouse_prehook('NEXT_GEN_XL', 'NEXT_GEN_XL')],
    database="RAW",
    schema="OPTIMISM"
) }}
```

To a minimal view config:

```sql
{{ config(
    alias="fact_blocks",
    database="RAW",
    schema="OPTIMISM"
) }}
```

The `materialized` key is omitted because `dbt_project.yml` sets it to `view` for the folder. Remove `lookback_days`, `unique_key`, `incremental_strategy`, `incremental_predicates`, `merge_exclude_columns`, `snowflake_warehouse`, and `pre_hook` -- none apply to views.

### SQL Body Changes for Flipside RAW Views

The Flipside RAW models use `build_date_cte_filter` in the WHERE clause:

```sql
where {{ build_date_cte_filter(
    date_column='block_timestamp',
    lookback_days=lookback_days
) }}
```

For a view, this macro call must be removed (views cannot use incremental predicates). The view should be a simple `SELECT ... FROM source` with type casting only. Remove the `{% set lookback_days = get_lookback_days() %}` line and the WHERE clause.

**Before:**
```sql
{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_blocks",
    materialized="incremental",
    unique_key=["block_number"],
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_timestamp')
    ],
    merge_exclude_columns=["block_number", "ingested_at"],
    snowflake_warehouse='NEXT_GEN_XL',
    pre_hook=[dynamic_warehouse_prehook('NEXT_GEN_XL', 'NEXT_GEN_XL')],
    database="RAW",
    schema="OPTIMISM"
) }}

select
    block_number::number(38,0) as block_number,
    ...
from {{ source("OPTIMISM_FLIPSIDE", "fact_blocks") }}
where {{ build_date_cte_filter(
    date_column='block_timestamp',
    lookback_days=lookback_days
) }}
```

**After:**
```sql
{{ config(
    alias="fact_blocks",
    database="RAW",
    schema="OPTIMISM"
) }}

-- RAW layer: View over Flipside source with explicit type enforcement
-- Type casting only, no transforms (stateless pass-through)

select
    block_number::number(38,0) as block_number,
    ...
from {{ source("OPTIMISM_FLIPSIDE", "fact_blocks") }}
```

### Schema.yml Updates

The RAW layer `schema.yml` files for Arbitrum, Optimism, and Gnosis contain `config: materialized: incremental`. Update these to remove the materialized key (let dbt_project.yml control it) or change to `view`:

- `models/chains/evm/arbitrum/flipside/raw/schema.yml`
- `models/chains/evm/optimism/flipside/raw/schema.yml`
- `models/chains/evm/gnosis/flipside/raw/schema.yml`

---

## TD-13: Optimism Warehouse Config

### Current State

All Optimism model files use `NEXT_GEN_XL`:

```sql
snowflake_warehouse='NEXT_GEN_XL',
pre_hook=[dynamic_warehouse_prehook('NEXT_GEN_XL', 'NEXT_GEN_XL')],
```

The Gold layer models already use the correct naming but the wrong warehouse:

```sql
-- gold_optimism_events.sql (already correct pattern!)
snowflake_warehouse='NEXTGEN_OPTIMISM_SMALL',
pre_hook=[dynamic_warehouse_prehook('NEXTGEN_OPTIMISM_SMALL', 'NEXTGEN_OPTIMISM_XL')],
```

Wait -- the Gold layer already uses `NEXTGEN_OPTIMISM_SMALL`/`NEXTGEN_OPTIMISM_XL`. Only the RAW, Bronze, and Silver layers use `NEXT_GEN_XL`.

### Files Using `NEXT_GEN_XL` (13 files)

**RAW layer (8 files) -- these will become views (no warehouse needed):**
- `raw_optimism_blocks.sql`
- `raw_optimism_events.sql`
- `raw_optimism_traces.sql`
- `raw_optimism_transactions.sql`
- `raw_optimism_genesis_dai_transfers.sql`
- `raw_optimism_genesis_susd_transfers.sql`
- `raw_optimism_genesis_usdce_transfers.sql`
- `raw_optimism_genesis_usdt_transfers.sql`

**Bronze layer (8 files):**
- `bronze_optimism_blocks.sql`
- `bronze_optimism_events.sql`
- `bronze_optimism_traces.sql`
- `bronze_optimism_transactions.sql`
- `bronze_optimism_genesis_dai_transfers.sql`
- `bronze_optimism_genesis_susd_transfers.sql`
- `bronze_optimism_genesis_usdce_transfers.sql`
- `bronze_optimism_genesis_usdt_transfers.sql`

**Silver layer (1 file -- the only active Silver):**
- `silver_optimism_events.sql`

### Files Already Using `NEXTGEN_OPTIMISM_SMALL`/`NEXTGEN_OPTIMISM_XL` (4 files)

- `gold_optimism_blocks.sql`
- `gold_optimism_events.sql`
- `gold_optimism_traces.sql`
- `gold_optimism_transactions.sql`

### Change Pattern

For Bronze and Silver files, replace:

```sql
snowflake_warehouse='NEXT_GEN_XL',
pre_hook=[dynamic_warehouse_prehook('NEXT_GEN_XL', 'NEXT_GEN_XL')],
```

With:

```sql
snowflake_warehouse='NEXTGEN_OPTIMISM_SMALL',
pre_hook=[dynamic_warehouse_prehook('NEXTGEN_OPTIMISM_SMALL', 'NEXTGEN_OPTIMISM_XL')],
```

For RAW files, the warehouse config is removed entirely (views do not use warehouses at query definition time -- the querying session's warehouse is used at read time).

---

## Implementation Plan

### Step 1: Verify Snowflake Warehouses Exist

Before making any changes, confirm that the target warehouses exist in Snowflake:

```sql
SHOW WAREHOUSES LIKE 'NEXTGEN_OPTIMISM%';
```

Expected: `NEXTGEN_OPTIMISM_SMALL` and `NEXTGEN_OPTIMISM_XL` should already exist (Gold layer references them). If they do not exist, stop and create them before proceeding.

### Step 2: Update dbt_project.yml (3 changes)

Change RAW materialization from `incremental` to `view` for:

1. `arbitrum.flipside.raw` (line ~204): `+materialized: incremental` -> `+materialized: view`
2. `optimism.flipside.raw` (line ~284): `+materialized: incremental` -> `+materialized: view`
3. `gnosis.flipside.raw` (line ~419): `+materialized: incremental` -> `+materialized: view`

### Step 3: Update Flipside RAW SQL Files (16 files)

For each of these chains (arbitrum, optimism, gnosis), update every RAW .sql file:

1. Remove `{% set lookback_days = get_lookback_days() %}` line
2. Simplify `{{ config(...) }}` to only `alias`, `database`, `schema`
3. Remove the `WHERE build_date_cte_filter(...)` clause
4. Update header comments to reflect view materialization

**Optimism has 8 RAW files** (4 standard + 4 genesis). The genesis RAW models (`raw_optimism_genesis_*_transfers.sql`) are static table reads from landing zone CSV -- verify they do not have incremental logic before converting to views.

**Arbitrum has 4 RAW files.**

**Gnosis has 4 RAW files** (disabled, but fix for consistency).

**Also audit Ethereum's 4 RAW files** for per-file config overrides conflicting with the existing `view` setting in dbt_project.yml.

### Step 4: Update RAW Schema.yml Files (3 files)

Remove `materialized: incremental` from config blocks in:
- `models/chains/evm/arbitrum/flipside/raw/schema.yml`
- `models/chains/evm/optimism/flipside/raw/schema.yml`
- `models/chains/evm/gnosis/flipside/raw/schema.yml`

### Step 5: Update Optimism Bronze + Silver Warehouse Config (9 files)

Search-and-replace in Bronze and Silver SQL files:

| Find | Replace |
|------|---------|
| `snowflake_warehouse='NEXT_GEN_XL'` | `snowflake_warehouse='NEXTGEN_OPTIMISM_SMALL'` |
| `dynamic_warehouse_prehook('NEXT_GEN_XL', 'NEXT_GEN_XL')` | `dynamic_warehouse_prehook('NEXTGEN_OPTIMISM_SMALL', 'NEXTGEN_OPTIMISM_XL')` |

Files:
- `bronze_optimism_blocks.sql`
- `bronze_optimism_events.sql`
- `bronze_optimism_traces.sql`
- `bronze_optimism_transactions.sql`
- `bronze_optimism_genesis_dai_transfers.sql`
- `bronze_optimism_genesis_susd_transfers.sql`
- `bronze_optimism_genesis_usdce_transfers.sql`
- `bronze_optimism_genesis_usdt_transfers.sql`
- `silver_optimism_events.sql`

### Step 6: Compile and Verify

```bash
cd ~/dbt/nextgen_dbt

# Verify RAW views compile correctly
dbt compile -s raw_arbitrum_blocks raw_optimism_blocks

# Verify Optimism Bronze compiles with correct warehouse
dbt compile -s bronze_optimism_blocks
# Inspect compiled SQL: should show NEXTGEN_OPTIMISM_SMALL

# Full Optimism compile check
dbt compile -s models/chains/evm/optimism/

# Spot-check materialization override works
dbt ls --resource-type model -s raw_optimism_blocks
# Should show materialization as view
```

---

## File Change Summary

| Category | Files | Change |
|----------|-------|--------|
| dbt_project.yml | 1 | 3 lines: `incremental` -> `view` for arbitrum, optimism, gnosis RAW |
| Arbitrum RAW SQL | 4 | Remove incremental config, lookback_days, WHERE clause |
| Optimism RAW SQL | 8 | Remove incremental config, lookback_days, WHERE clause, warehouse |
| Gnosis RAW SQL | 4 | Remove incremental config, lookback_days, WHERE clause |
| Ethereum RAW SQL | 4 | Audit only: verify per-file config does not conflict with dbt_project.yml |
| Optimism Bronze SQL | 8 | `NEXT_GEN_XL` -> `NEXTGEN_OPTIMISM_SMALL`/`NEXTGEN_OPTIMISM_XL` |
| Optimism Silver SQL | 1 | `NEXT_GEN_XL` -> `NEXTGEN_OPTIMISM_SMALL`/`NEXTGEN_OPTIMISM_XL` |
| RAW schema.yml | 3 | Remove `materialized: incremental` from config blocks |
| **Total** | **~33** | |

---

## Dependencies

- **Phase 4 must be complete** before starting Phase 5. Phase 4 creates provider-specific macros that touch Bronze files. If Phase 5's Optimism Bronze warehouse changes are applied first, Phase 4 will have merge conflicts on the same files.
- **No downstream blockers.** Phase 5 is the last phase touching model SQL. Phases 6-8 only modify schema.yml, test files, and config.

---

## Verification Checklist

- [ ] `SHOW WAREHOUSES LIKE 'NEXTGEN_OPTIMISM%'` returns both `_SMALL` and `_XL`
- [ ] `dbt compile -s models/chains/evm/optimism/` succeeds with no errors
- [ ] `dbt compile -s models/chains/evm/arbitrum/` succeeds with no errors
- [ ] Compiled Bronze Optimism SQL references `NEXTGEN_OPTIMISM_SMALL` (not `NEXT_GEN_XL`)
- [ ] `dbt ls --resource-type model -s raw_optimism_blocks` shows materialization as `view`
- [ ] `dbt run -s raw_optimism_blocks --target dev` materializes as a view (not a table)
- [ ] `dbt run -s bronze_optimism_blocks --target dev` runs successfully with `NEXTGEN_OPTIMISM_SMALL`
- [ ] No remaining references to `NEXT_GEN_XL` anywhere in the codebase: `grep -r "NEXT_GEN_XL" models/` returns empty
- [ ] No remaining `+materialized: incremental` for Flipside/Dune RAW layers in dbt_project.yml

---

## What NOT To Do

- **Do NOT change Goldsky RAW models to views.** Goldsky RAW models perform `QUALIFY ROW_NUMBER()` deduplication that must materialize. Only Flipside and Dune RAW layers are true pass-throughs.
- **Do NOT rename warehouses in Snowflake.** Only update dbt configs to reference the correct existing warehouse names. Verify they exist first.
- **Do NOT modify any Bronze, Silver, or Gold materialization settings.** Only RAW layer materialization changes.
- **Do NOT change Optimism model logic.** Only warehouse naming in config blocks. The SELECT statements, CTEs, and WHERE clauses remain untouched in Bronze/Silver/Gold.
- **Do NOT drop the existing RAW incremental tables after switching to views.** dbt will handle the transition, but existing tables should be cleaned up manually after verification (outside this PR's scope).
- **Do NOT modify disabled chains' RAW model SQL** beyond config cleanup. Gnosis is disabled and untested -- keep changes minimal.
