# Phase 4: Standardize Optimism Warehouse Configuration

**PR Title:** `fix: standardize Optimism warehouse naming to NEXTGEN_OPTIMISM_* pattern`
**Risk Level:** Medium
**Estimated Effort:** 1-2 hours
**Files Modified:** 20 (of 24 total Optimism models; 4 have no warehouse config to change)

## Items Addressed

- **TD-07:** Optimism uses `NEXT_GEN_XL` warehouse for all models instead of chain-specific `NEXTGEN_OPTIMISM_*` warehouses
- **TD-08:** Optimism `dynamic_warehouse_prehook` passes the same warehouse (`NEXT_GEN_XL`) for both `small_warehouse` and `large_warehouse` parameters, defeating the dynamic sizing behavior

## Dependencies

- **Depends on:** Phase 3 (modifies the same bronze files)
- **Blocks:** Nothing

## Problem Statement

Every other chain follows the naming convention `NEXTGEN_<CHAIN>_SMALL` for incremental runs and `NEXTGEN_<CHAIN>_XL` for full refreshes. Optimism instead uses a single warehouse named `NEXT_GEN_XL` everywhere. This causes two issues:

1. **Non-standard naming:** `NEXT_GEN_XL` does not follow the `NEXTGEN_<CHAIN>_<SIZE>` pattern, making it hard to identify which chain is consuming warehouse credits.
2. **Defeated dynamic sizing:** The `dynamic_warehouse_prehook` macro accepts two parameters (`small_warehouse`, `large_warehouse`) and selects between them based on run mode. When both parameters are `NEXT_GEN_XL`, the macro always resolves to `NEXT_GEN_XL` regardless of whether it is an incremental run or a full refresh. This means Optimism always runs on an XL warehouse, even for small incremental loads that should use `SMALL`.

## Pre-Requisite: Warehouse Creation

The new warehouses **must exist in Snowflake before this PR is merged**. An admin needs to run the following DDL. **Do NOT run these commands yourself or via dbt.**

```sql
-- Run these as a Snowflake admin BEFORE merging the PR
CREATE WAREHOUSE IF NOT EXISTS NEXTGEN_OPTIMISM_SMALL
  WAREHOUSE_SIZE = 'SMALL'
  AUTO_SUSPEND = 60
  AUTO_RESUME = TRUE
  INITIALLY_SUSPENDED = TRUE;

CREATE WAREHOUSE IF NOT EXISTS NEXTGEN_OPTIMISM_XL
  WAREHOUSE_SIZE = 'X-LARGE'
  AUTO_SUSPEND = 60
  AUTO_RESUME = TRUE
  INITIALLY_SUSPENDED = TRUE;
```

Confirm with the Snowflake admin that both warehouses are created and that the dbt service role has USAGE privileges on them before merging.

## Pattern Reference (Ethereum -- correct pattern)

Ethereum demonstrates the correct configuration. Every model uses `NEXTGEN_ETHEREUM_SMALL` as the static `snowflake_warehouse` and passes `NEXTGEN_ETHEREUM_SMALL` / `NEXTGEN_ETHEREUM_XL` to the prehook:

**Raw layer (Ethereum):**
```sql
{{ config(
    ...
    snowflake_warehouse='NEXTGEN_ETHEREUM_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_ETHEREUM_SMALL', 'NEXTGEN_ETHEREUM_XL')],
    ...
) }}
```

**Bronze layer (Ethereum):**
```sql
{{ config(
    ...
    snowflake_warehouse='NEXTGEN_ETHEREUM_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_ETHEREUM_SMALL', 'NEXTGEN_ETHEREUM_XL')],
    ...
) }}
```

**How `dynamic_warehouse_prehook` works:**
```sql
{% macro dynamic_warehouse_prehook(small_warehouse, large_warehouse) %}
{%- if var('test_mode', false) %}
USE WAREHOUSE {{ small_warehouse }}       -- test_mode -> SMALL
{%- elif flags.FULL_REFRESH %}
USE WAREHOUSE {{ large_warehouse }}       -- full-refresh -> XL
{%- else %}
USE WAREHOUSE {{ small_warehouse }}       -- incremental -> SMALL
{%- endif %}
{% endmacro %}
```

When both arguments are `NEXT_GEN_XL`, all three branches resolve to `NEXT_GEN_XL`. The fix is to pass `NEXTGEN_OPTIMISM_SMALL` as the first argument and `NEXTGEN_OPTIMISM_XL` as the second.

## Changes

For every file below, there are two types of change:

- **Type A (incremental models):** Change `snowflake_warehouse` AND `pre_hook` (two lines per file)
- **Type B (table-materialized models):** Change `snowflake_warehouse` only (one line per file; these have no `pre_hook`)

### Raw Layer (6 files)

**Files with Type A changes (incremental models):**

#### `raw/raw_optimism_blocks.sql`
```
BEFORE:
    snowflake_warehouse='NEXT_GEN_XL',
    pre_hook=[dynamic_warehouse_prehook('NEXT_GEN_XL', 'NEXT_GEN_XL')],

AFTER:
    snowflake_warehouse='NEXTGEN_OPTIMISM_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_OPTIMISM_SMALL', 'NEXTGEN_OPTIMISM_XL')],
```

#### `raw/raw_optimism_events.sql`
```
BEFORE:
    snowflake_warehouse='NEXT_GEN_XL',
    pre_hook=[dynamic_warehouse_prehook('NEXT_GEN_XL', 'NEXT_GEN_XL')],

AFTER:
    snowflake_warehouse='NEXTGEN_OPTIMISM_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_OPTIMISM_SMALL', 'NEXTGEN_OPTIMISM_XL')],
```

#### `raw/raw_optimism_traces.sql`
```
BEFORE:
    snowflake_warehouse='NEXT_GEN_XL',
    pre_hook=[dynamic_warehouse_prehook('NEXT_GEN_XL', 'NEXT_GEN_XL')],

AFTER:
    snowflake_warehouse='NEXTGEN_OPTIMISM_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_OPTIMISM_SMALL', 'NEXTGEN_OPTIMISM_XL')],
```

#### `raw/raw_optimism_transactions.sql`
```
BEFORE:
    snowflake_warehouse='NEXT_GEN_XL',
    pre_hook=[dynamic_warehouse_prehook('NEXT_GEN_XL', 'NEXT_GEN_XL')],

AFTER:
    snowflake_warehouse='NEXTGEN_OPTIMISM_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_OPTIMISM_SMALL', 'NEXTGEN_OPTIMISM_XL')],
```

**Files with NO warehouse config (genesis table models -- no changes needed):**

The following 4 raw genesis models are materialized as `table` and do not specify a `snowflake_warehouse` or `pre_hook`. They use the default warehouse. **No changes needed:**

- `raw/raw_optimism_genesis_dai_transfers.sql`
- `raw/raw_optimism_genesis_susd_transfers.sql`
- `raw/raw_optimism_genesis_usdce_transfers.sql`
- `raw/raw_optimism_genesis_usdt_transfers.sql`

### Bronze Layer (8 files)

**Files with Type A changes (incremental models):**

#### `bronze/bronze_optimism_blocks.sql`
```
BEFORE:
    snowflake_warehouse='NEXT_GEN_XL',
    pre_hook=[dynamic_warehouse_prehook('NEXT_GEN_XL', 'NEXT_GEN_XL')],

AFTER:
    snowflake_warehouse='NEXTGEN_OPTIMISM_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_OPTIMISM_SMALL', 'NEXTGEN_OPTIMISM_XL')],
```

#### `bronze/bronze_optimism_events.sql`
```
BEFORE:
    snowflake_warehouse='NEXT_GEN_XL',
    pre_hook=[dynamic_warehouse_prehook('NEXT_GEN_XL', 'NEXT_GEN_XL')],

AFTER:
    snowflake_warehouse='NEXTGEN_OPTIMISM_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_OPTIMISM_SMALL', 'NEXTGEN_OPTIMISM_XL')],
```

#### `bronze/bronze_optimism_traces.sql`
```
BEFORE:
    snowflake_warehouse='NEXT_GEN_XL',
    pre_hook=[dynamic_warehouse_prehook('NEXT_GEN_XL', 'NEXT_GEN_XL')],

AFTER:
    snowflake_warehouse='NEXTGEN_OPTIMISM_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_OPTIMISM_SMALL', 'NEXTGEN_OPTIMISM_XL')],
```

#### `bronze/bronze_optimism_transactions.sql`
```
BEFORE:
    snowflake_warehouse='NEXT_GEN_XL',
    pre_hook=[dynamic_warehouse_prehook('NEXT_GEN_XL', 'NEXT_GEN_XL')],

AFTER:
    snowflake_warehouse='NEXTGEN_OPTIMISM_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_OPTIMISM_SMALL', 'NEXTGEN_OPTIMISM_XL')],
```

**Files with Type B changes (table-materialized genesis bronze models):**

#### `bronze/bronze_optimism_genesis_dai_transfers.sql`
```
BEFORE:
    snowflake_warehouse='NEXT_GEN_XL',

AFTER:
    snowflake_warehouse='NEXTGEN_OPTIMISM_SMALL',
```

#### `bronze/bronze_optimism_genesis_susd_transfers.sql`
```
BEFORE:
    snowflake_warehouse='NEXT_GEN_XL',

AFTER:
    snowflake_warehouse='NEXTGEN_OPTIMISM_SMALL',
```

#### `bronze/bronze_optimism_genesis_usdce_transfers.sql`
```
BEFORE:
    snowflake_warehouse='NEXT_GEN_XL',

AFTER:
    snowflake_warehouse='NEXTGEN_OPTIMISM_SMALL',
```

#### `bronze/bronze_optimism_genesis_usdt_transfers.sql`
```
BEFORE:
    snowflake_warehouse='NEXT_GEN_XL',

AFTER:
    snowflake_warehouse='NEXTGEN_OPTIMISM_SMALL',
```

### Silver Layer (4 files, 1 active)

**Files with Type A changes (incremental models):**

#### `silver/silver_optimism_events.sql`
```
BEFORE:
    snowflake_warehouse='NEXT_GEN_XL',
    pre_hook=[dynamic_warehouse_prehook('NEXT_GEN_XL', 'NEXT_GEN_XL')],

AFTER:
    snowflake_warehouse='NEXTGEN_OPTIMISM_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_OPTIMISM_SMALL', 'NEXTGEN_OPTIMISM_XL')],
```

**Disabled models -- no changes needed:**

The following 3 silver models have `enabled=false` and contain no warehouse configuration. **No changes needed:**

- `silver/silver_optimism_blocks.sql`
- `silver/silver_optimism_traces.sql`
- `silver/silver_optimism_transactions.sql`

### Gold Layer (4 files)

**Files with Type A changes (incremental models):**

#### `gold/gold_optimism_blocks.sql`
```
BEFORE:
    snowflake_warehouse='NEXT_GEN_XL',
    pre_hook=[dynamic_warehouse_prehook('NEXT_GEN_XL', 'NEXT_GEN_XL')],

AFTER:
    snowflake_warehouse='NEXTGEN_OPTIMISM_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_OPTIMISM_SMALL', 'NEXTGEN_OPTIMISM_XL')],
```

#### `gold/gold_optimism_events.sql`
```
BEFORE:
    snowflake_warehouse='NEXT_GEN_XL',
    pre_hook=[dynamic_warehouse_prehook('NEXT_GEN_XL', 'NEXT_GEN_XL')],

AFTER:
    snowflake_warehouse='NEXTGEN_OPTIMISM_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_OPTIMISM_SMALL', 'NEXTGEN_OPTIMISM_XL')],
```

#### `gold/gold_optimism_traces.sql`
```
BEFORE:
    snowflake_warehouse='NEXT_GEN_XL',
    pre_hook=[dynamic_warehouse_prehook('NEXT_GEN_XL', 'NEXT_GEN_XL')],

AFTER:
    snowflake_warehouse='NEXTGEN_OPTIMISM_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_OPTIMISM_SMALL', 'NEXTGEN_OPTIMISM_XL')],
```

#### `gold/gold_optimism_transactions.sql`
```
BEFORE:
    snowflake_warehouse='NEXT_GEN_XL',
    pre_hook=[dynamic_warehouse_prehook('NEXT_GEN_XL', 'NEXT_GEN_XL')],

AFTER:
    snowflake_warehouse='NEXTGEN_OPTIMISM_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_OPTIMISM_SMALL', 'NEXTGEN_OPTIMISM_XL')],
```

## Complete File List

All paths are relative to `nextgen_dbt/models/chains/evm/optimism/flipside/`.

| # | File | Change Type | `snowflake_warehouse` | `dynamic_warehouse_prehook` |
|---|------|-------------|----------------------|----------------------------|
| 1 | `raw/raw_optimism_blocks.sql` | Type A | `NEXT_GEN_XL` -> `NEXTGEN_OPTIMISM_SMALL` | `('NEXT_GEN_XL', 'NEXT_GEN_XL')` -> `('NEXTGEN_OPTIMISM_SMALL', 'NEXTGEN_OPTIMISM_XL')` |
| 2 | `raw/raw_optimism_events.sql` | Type A | `NEXT_GEN_XL` -> `NEXTGEN_OPTIMISM_SMALL` | `('NEXT_GEN_XL', 'NEXT_GEN_XL')` -> `('NEXTGEN_OPTIMISM_SMALL', 'NEXTGEN_OPTIMISM_XL')` |
| 3 | `raw/raw_optimism_traces.sql` | Type A | `NEXT_GEN_XL` -> `NEXTGEN_OPTIMISM_SMALL` | `('NEXT_GEN_XL', 'NEXT_GEN_XL')` -> `('NEXTGEN_OPTIMISM_SMALL', 'NEXTGEN_OPTIMISM_XL')` |
| 4 | `raw/raw_optimism_transactions.sql` | Type A | `NEXT_GEN_XL` -> `NEXTGEN_OPTIMISM_SMALL` | `('NEXT_GEN_XL', 'NEXT_GEN_XL')` -> `('NEXTGEN_OPTIMISM_SMALL', 'NEXTGEN_OPTIMISM_XL')` |
| 5 | `raw/raw_optimism_genesis_dai_transfers.sql` | None | No warehouse config | N/A |
| 6 | `raw/raw_optimism_genesis_susd_transfers.sql` | None | No warehouse config | N/A |
| 7 | `raw/raw_optimism_genesis_usdce_transfers.sql` | None | No warehouse config | N/A |
| 8 | `raw/raw_optimism_genesis_usdt_transfers.sql` | None | No warehouse config | N/A |
| 9 | `bronze/bronze_optimism_blocks.sql` | Type A | `NEXT_GEN_XL` -> `NEXTGEN_OPTIMISM_SMALL` | `('NEXT_GEN_XL', 'NEXT_GEN_XL')` -> `('NEXTGEN_OPTIMISM_SMALL', 'NEXTGEN_OPTIMISM_XL')` |
| 10 | `bronze/bronze_optimism_events.sql` | Type A | `NEXT_GEN_XL` -> `NEXTGEN_OPTIMISM_SMALL` | `('NEXT_GEN_XL', 'NEXT_GEN_XL')` -> `('NEXTGEN_OPTIMISM_SMALL', 'NEXTGEN_OPTIMISM_XL')` |
| 11 | `bronze/bronze_optimism_traces.sql` | Type A | `NEXT_GEN_XL` -> `NEXTGEN_OPTIMISM_SMALL` | `('NEXT_GEN_XL', 'NEXT_GEN_XL')` -> `('NEXTGEN_OPTIMISM_SMALL', 'NEXTGEN_OPTIMISM_XL')` |
| 12 | `bronze/bronze_optimism_transactions.sql` | Type A | `NEXT_GEN_XL` -> `NEXTGEN_OPTIMISM_SMALL` | `('NEXT_GEN_XL', 'NEXT_GEN_XL')` -> `('NEXTGEN_OPTIMISM_SMALL', 'NEXTGEN_OPTIMISM_XL')` |
| 13 | `bronze/bronze_optimism_genesis_dai_transfers.sql` | Type B | `NEXT_GEN_XL` -> `NEXTGEN_OPTIMISM_SMALL` | N/A (table materialized) |
| 14 | `bronze/bronze_optimism_genesis_susd_transfers.sql` | Type B | `NEXT_GEN_XL` -> `NEXTGEN_OPTIMISM_SMALL` | N/A (table materialized) |
| 15 | `bronze/bronze_optimism_genesis_usdce_transfers.sql` | Type B | `NEXT_GEN_XL` -> `NEXTGEN_OPTIMISM_SMALL` | N/A (table materialized) |
| 16 | `bronze/bronze_optimism_genesis_usdt_transfers.sql` | Type B | `NEXT_GEN_XL` -> `NEXTGEN_OPTIMISM_SMALL` | N/A (table materialized) |
| 17 | `silver/silver_optimism_events.sql` | Type A | `NEXT_GEN_XL` -> `NEXTGEN_OPTIMISM_SMALL` | `('NEXT_GEN_XL', 'NEXT_GEN_XL')` -> `('NEXTGEN_OPTIMISM_SMALL', 'NEXTGEN_OPTIMISM_XL')` |
| 18 | `silver/silver_optimism_blocks.sql` | None | Disabled (`enabled=false`) | N/A |
| 19 | `silver/silver_optimism_traces.sql` | None | Disabled (`enabled=false`) | N/A |
| 20 | `silver/silver_optimism_transactions.sql` | None | Disabled (`enabled=false`) | N/A |
| 21 | `gold/gold_optimism_blocks.sql` | Type A | `NEXT_GEN_XL` -> `NEXTGEN_OPTIMISM_SMALL` | `('NEXT_GEN_XL', 'NEXT_GEN_XL')` -> `('NEXTGEN_OPTIMISM_SMALL', 'NEXTGEN_OPTIMISM_XL')` |
| 22 | `gold/gold_optimism_events.sql` | Type A | `NEXT_GEN_XL` -> `NEXTGEN_OPTIMISM_SMALL` | `('NEXT_GEN_XL', 'NEXT_GEN_XL')` -> `('NEXTGEN_OPTIMISM_SMALL', 'NEXTGEN_OPTIMISM_XL')` |
| 23 | `gold/gold_optimism_traces.sql` | Type A | `NEXT_GEN_XL` -> `NEXTGEN_OPTIMISM_SMALL` | `('NEXT_GEN_XL', 'NEXT_GEN_XL')` -> `('NEXTGEN_OPTIMISM_SMALL', 'NEXTGEN_OPTIMISM_XL')` |
| 24 | `gold/gold_optimism_transactions.sql` | Type A | `NEXT_GEN_XL` -> `NEXTGEN_OPTIMISM_SMALL` | `('NEXT_GEN_XL', 'NEXT_GEN_XL')` -> `('NEXTGEN_OPTIMISM_SMALL', 'NEXTGEN_OPTIMISM_XL')` |

**Summary:** 16 Type A changes (two lines each), 4 Type B changes (one line each), 4 files skipped (no warehouse config), 4 files skipped (disabled).

## Find-and-Replace Instructions

This can be done with two global find-and-replace operations scoped to the `models/chains/evm/optimism/` directory:

**Replace 1 -- warehouse name:**
```
Find:    NEXT_GEN_XL
Replace: NEXTGEN_OPTIMISM_SMALL
```
This handles all `snowflake_warehouse` lines and the first argument of every `dynamic_warehouse_prehook` call.

**Replace 2 -- prehook second argument:**
After Replace 1, the prehook lines will read `dynamic_warehouse_prehook('NEXTGEN_OPTIMISM_SMALL', 'NEXTGEN_OPTIMISM_SMALL')`. Fix the second argument:
```
Find:    dynamic_warehouse_prehook('NEXTGEN_OPTIMISM_SMALL', 'NEXTGEN_OPTIMISM_SMALL')
Replace: dynamic_warehouse_prehook('NEXTGEN_OPTIMISM_SMALL', 'NEXTGEN_OPTIMISM_XL')
```

**Verify:** After both replacements, confirm there are zero remaining occurrences of `NEXT_GEN_XL` in the Optimism directory:
```bash
grep -r "NEXT_GEN_XL" nextgen_dbt/models/chains/evm/optimism/
# Expected: no output
```

## Verification Checklist

- [ ] **Pre-merge:** Confirm `NEXTGEN_OPTIMISM_SMALL` warehouse exists in Snowflake
- [ ] **Pre-merge:** Confirm `NEXTGEN_OPTIMISM_XL` warehouse exists in Snowflake
- [ ] **Pre-merge:** Confirm dbt service role has USAGE on both new warehouses
- [ ] **Pre-merge:** Zero occurrences of `NEXT_GEN_XL` in `models/chains/evm/optimism/` (run the grep above)
- [ ] **Pre-merge:** All 16 Type A files have `snowflake_warehouse='NEXTGEN_OPTIMISM_SMALL'` AND `dynamic_warehouse_prehook('NEXTGEN_OPTIMISM_SMALL', 'NEXTGEN_OPTIMISM_XL')`
- [ ] **Pre-merge:** All 4 Type B files have `snowflake_warehouse='NEXTGEN_OPTIMISM_SMALL'`
- [ ] **Pre-merge:** `dbt compile -s +gold_optimism_blocks` succeeds from `~/dbt/nextgen_dbt/`
- [ ] **Pre-merge:** `dbt compile -s +gold_optimism_events` succeeds from `~/dbt/nextgen_dbt/`
- [ ] **Pre-merge:** Spot-check compiled SQL for `gold_optimism_blocks` -- confirm the pre-hook emits `USE WAREHOUSE NEXTGEN_OPTIMISM_SMALL` (normal) and `USE WAREHOUSE NEXTGEN_OPTIMISM_XL` (with `--full-refresh`)
- [ ] **Post-merge:** Run one model incrementally and verify Snowflake query history shows `NEXTGEN_OPTIMISM_SMALL` was used
- [ ] **Post-merge:** Run one model with `--full-refresh` and verify Snowflake query history shows `NEXTGEN_OPTIMISM_XL` was used
- [ ] **Post-merge:** Confirm the old `NEXT_GEN_XL` warehouse can be suspended/removed once no other chains reference it (check with `grep -r "NEXT_GEN_XL" nextgen_dbt/` to see if any non-Optimism models still use it)

## What NOT To Do

- **Do NOT run `CREATE WAREHOUSE` commands yourself.** Warehouse creation is a Snowflake admin operation. Provide the SQL to the admin and wait for confirmation.
- **Do NOT change the `snowflake_warehouse` to `NEXTGEN_OPTIMISM_XL`.** The static `snowflake_warehouse` config should always be the SMALL warehouse. The XL warehouse is only used via the `dynamic_warehouse_prehook` during `--full-refresh` runs.
- **Do NOT modify the disabled silver models** (`silver_optimism_blocks.sql`, `silver_optimism_traces.sql`, `silver_optimism_transactions.sql`). They have `enabled=false` and contain no warehouse configuration.
- **Do NOT modify the raw genesis models** (`raw_optimism_genesis_*.sql`). They are small `table`-materialized models with no explicit warehouse config and run on the default warehouse.
- **Do NOT change any SQL logic, column lists, or incremental strategies.** This PR is config-only. If you find yourself editing anything inside a `select` statement, stop -- you are in the wrong file or making the wrong change.
- **Do NOT run `dbt run --target prod`.** All testing should be done in your dev schema.
- **Do NOT drop `NEXT_GEN_XL`** until you have confirmed no other chain or model references it. Run a repo-wide grep first.
