# Phase 04: Update Unified `fact_evm_blocks` and Downstream Consumers

## Status: ✅ COMPLETE
**Started:** 2026-02-20
**Completed:** 2026-02-20

## Summary

Align the unified `fact_evm_blocks` model (`models/chains/evm/_all/fact_evm_blocks.sql`) with the new slim Gold blocks schema. The unified model currently expects the old 42-column schema from Gold. After Phase 03, Gold outputs 26 columns + VARIANT.

## Prerequisite

Phase 03 must be complete (Gold blocks using `gold_columns('evm', 'blocks')` macro).

## Current State

The unified blocks model does `SELECT *` from each Gold blocks model via `build_evm_union_all_sql('blocks')`. Its outer SELECT then references specific columns. If Gold's column set changed (42 → 26), the outer SELECT may reference columns that no longer exist as top-level columns.

## Analysis Required

Before implementing, audit `fact_evm_blocks.sql`:

1. Does the outer SELECT reference any of the removed columns directly?
   - `blob_gas_used`, `excess_blob_gas`, `parent_beacon_block_root`
   - `withdrawals`, `withdrawals_root`, `requests_hash`
   - `mix_hash`, `difficulty`, `total_difficulty`, `sha3_uncles`, `uncle_blocks`
   - `builder_name`, `builder_censors`, `builder_entity`, `builder_category`

2. Does any downstream model read from `GOLD.EVM.FACT_BLOCKS` and reference these columns?

3. Is `fact_evm_blocks` currently enabled and running in production, or is it still in development?

## Implementation Options

### Option A: Clean outer SELECT (recommended)

Update the unified model's outer SELECT to match the new 26-column Gold schema:

```sql
select
    {{ gold_columns('evm', 'blocks') }},
    _dbt_load_type
from unified_blocks
where ...
```

This makes the unified blocks model use the same macro as per-chain Gold models. Schema alignment is guaranteed by construction.

### Option B: Preserve removed columns via VARIANT extraction

If downstream consumers depend on removed columns (e.g., `blob_gas_used`), the unified model can re-extract them from the VARIANT:

```sql
select
    {{ gold_columns('evm', 'blocks') }},
    additional_chain_metadata:blobs:blob_gas_used::number as blob_gas_used,
    additional_chain_metadata:builder_enrichment:builder_name::varchar as builder_name,
    ...
    _dbt_load_type
from unified_blocks
where ...
```

This preserves backward compatibility for consumers while keeping Gold clean. But it re-promotes columns we deliberately removed — use only if downstream consumers are identified and cannot be migrated.

### Option C: Defer (if unified blocks is not yet active)

If `fact_evm_blocks` is not yet running in production or has no downstream consumers, defer this phase. Track as tech debt alongside the broader unified schema alignment work (also needed for `fact_evm_transactions`).

## Acceptance Criteria

- [ ] `fact_evm_blocks` compiles without error with the new Gold schema
- [ ] Downstream consumers identified and either migrated or accommodated
- [ ] Schema alignment between per-chain Gold and unified verified

## Test Plan

- [ ] `dbt compile -s fact_evm_blocks` — zero errors
- [ ] Compare compiled SQL column list against `gold_schema.sql` blocks definition
- [ ] If downstream consumers exist: verify they still get the data they need (via VARIANT extraction or direct column)

## Risk

This phase has the highest risk because it affects the shared unified layer. If the unified model is already running and downstream models depend on removed columns (e.g., a dashboard querying `blob_gas_used` from `GOLD.EVM.FACT_BLOCKS`), removing those columns would break them.

**Mitigation:** Audit downstream dependencies before implementing. If dependencies exist, use Option B (VARIANT extraction) as a bridge while migrating consumers.

## Documentation Updates

- [ ] Update unified blocks schema.yml
- [ ] Document any VARIANT extraction columns in the unified model (if Option B)
- [ ] Update `unified_evm_architecture_evaluation.md` if the unified blocks approach differs from the per-chain pattern
