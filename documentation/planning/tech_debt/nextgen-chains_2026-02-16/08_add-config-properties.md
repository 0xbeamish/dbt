# PR 08: Add cluster_by, tags, and on_schema_change to All Models -- 📋 PENDING

**Risk Level:** LOW (config-only changes, no SQL logic changes)
**Estimated Effort:** Large (4-6 hours — many files, but mechanical)
**Files Modified:** ~348 model files
**Files Created:** 0
**Dependencies:** Ideally after PRs 03-06 (to avoid merge conflicts on Gold files)
**Blocks:** None
**Status:** 📋 PENDING -- 0 instances of `on_schema_change` found in chain models. Tags and on_schema_change not yet added.

---

## Context

Three config properties are missing across the codebase:
- **`cluster_by`**: Only 108/348 models define it (31%). Missing on all Bronze and most Silver/Raw files.
- **`tags`**: Only 4/348 models have tags. Cannot run `dbt run -s tag:bronze` today.
- **`on_schema_change`**: 0/348 models define it. Schema drift goes undetected.

---

## Config Standards

### cluster_by

| Layer | cluster_by Value | Rationale |
|-------|-----------------|-----------|
| Raw | `["block_timestamp"]` | Raw uses `block_timestamp` (no `block_date` yet) |
| Bronze | `["block_date"]` | `block_date` computed at Bronze level |
| Silver | `["block_date"]` | Carried forward from Bronze |
| Gold (chain) | `["block_date"]` | Already present on most Gold models |
| Gold (unified) | `["artemis_chain_id", "block_date"]` | Cross-chain queries filter by chain first |

### tags

| Layer | tags Value |
|-------|-----------|
| Raw | `["raw", "<chain>"]` |
| Bronze | `["bronze", "<chain>"]` |
| Silver | `["silver", "<chain>"]` |
| Gold (chain) | `["gold", "<chain>"]` |
| Gold (unified) | `["evm_facts"]` (already present) |

Examples:
- `raw_arbitrum_blocks.sql` → `tags=["raw", "arbitrum"]`
- `bronze_ethereum_events.sql` → `tags=["bronze", "ethereum"]`
- `gold_kaia_transactions.sql` → `tags=["gold", "kaia"]`

### on_schema_change

| Layer | on_schema_change Value | Rationale |
|-------|----------------------|-----------|
| Raw | `"sync_all_columns"` | Raw should adapt to upstream source changes |
| Bronze | `"sync_all_columns"` | Bronze should adapt to Raw changes |
| Silver | `"fail"` | Silver has a defined contract; schema changes should be explicit |
| Gold | `"fail"` | Gold has a defined contract; schema changes should be explicit |

---

## Step-by-Step Implementation

### Step 1: Add `cluster_by` to all models missing it

**Pattern for Raw models (currently missing):**

BEFORE:
```sql
{{ config(
    alias="raw_blocks",
    materialized="incremental",
    unique_key="block_number",
    incremental_strategy="merge",
    ...
) }}
```

AFTER:
```sql
{{ config(
    alias="raw_blocks",
    materialized="incremental",
    unique_key="block_number",
    incremental_strategy="merge",
    cluster_by=["block_timestamp"],
    ...
) }}
```

**Pattern for Bronze/Silver/Gold models (currently missing):**

Add `cluster_by=["block_date"]` to each config block. Place it after `merge_exclude_columns` for consistency.

### Step 2: Add `tags` to all models

Add `tags=["<layer>", "<chain>"]` to each config block. Place it at the end of the config block (before the closing `)`).

BEFORE:
```sql
{{ config(
    ...
    database="BRONZE",
    schema="ARBITRUM"
) }}
```

AFTER:
```sql
{{ config(
    ...
    database="BRONZE",
    schema="ARBITRUM",
    tags=["bronze", "arbitrum"]
) }}
```

### Step 3: Add `on_schema_change` to all incremental models

Add to each model's config block, after `incremental_strategy`:

```sql
{{ config(
    ...
    incremental_strategy="merge",
    on_schema_change="sync_all_columns",  -- for Raw/Bronze
    -- or --
    on_schema_change="fail",              -- for Silver/Gold
    ...
) }}
```

---

## Batch Execution Strategy

Because this PR touches 348 files, use a systematic approach:

1. **Batch by layer + chain** (not by config property). This ensures each file is opened and edited once.
2. **Use find/sed for mechanical changes** or a script:
   ```bash
   # Example: Add tags to all arbitrum bronze models
   # (pseudo-code — implement as appropriate)
   for file in nextgen_dbt/models/chains/evm/arbitrum/flipside/bronze/*.sql; do
       # Add tags=["bronze", "arbitrum"] to config block
   done
   ```
3. **Process one chain at a time.** Verify compilation after each chain.

---

## Verification Checklist

1. **Full project compilation:**
   ```bash
   cd ~/dbt/nextgen_dbt && source syncenv
   dbt compile 2>&1 | grep -i error
   ```
   Expected: Zero errors.

2. **Verify tags work:**
   ```bash
   dbt ls -s tag:bronze --resource-type model | wc -l
   # Should return ~91 (all bronze models)

   dbt ls -s tag:gold --resource-type model | wc -l
   # Should return ~81 (all gold chain models)

   dbt ls -s tag:arbitrum --resource-type model | wc -l
   # Should return ~8 (raw + bronze + silver + gold for arbitrum)
   ```

3. **Verify cluster_by applied:**
   ```bash
   dbt compile -s bronze_arbitrum_events
   # Check compiled SQL for CLUSTER BY clause
   ```

4. **Spot-check on_schema_change:**
   ```bash
   grep -r "on_schema_change" nextgen_dbt/models/chains/ | wc -l
   # Should return ~348
   ```

---

## What NOT To Do

1. **Do NOT change any SQL logic.** This PR is config-only. Do not add, remove, or reorder any SELECT columns, WHERE clauses, or CTEs.

2. **Do NOT add tags to models in `nextgen_dbt/models/core/`.** This PR scope is `models/chains/` only.

3. **Do NOT use `on_schema_change="append_new_columns"`.** This is unsafe for incremental merge strategy — it can cause column mismatches between existing and new rows.

4. **Do NOT add `cluster_by` to view-materialized models** (e.g., `raw_celo_l1_transactions.sql`). Views do not support clustering.

5. **Do NOT change existing `cluster_by` values.** The 108 models that already have `cluster_by` should be left as-is. Only add to models that are missing it.

6. **Do NOT add `tags` to the unified EVM models** (`fact_evm_events.sql`, etc.) — they already have `tags=["evm_facts"]`.
