# Phase 03: Update Gold Blocks to Use `gold_columns('evm', 'blocks')` Macro

## Status: ✅ COMPLETE
**Started:** 2026-02-20
**Completed:** 2026-02-20

## Summary

With Bronze outputting the slim column set + VARIANT (Phase 02), Gold blocks becomes a pure passthrough — identical to what was done for transactions, events, and traces. Replace the hardcoded SELECT in all 21 Gold blocks models with `{{ gold_columns('evm', 'blocks') }}`.

## Prerequisite

Phase 02 must be complete and Bronze blocks `--full-refresh`'d. Gold reads from Bronze (or Silver for some chains). If Bronze still has the old schema, the macro will reference columns that don't exist.

## Current State (post-Phase 02)

Gold blocks models currently have ~42-column SELECT lists with:
- NULL-padding expressions (`null::number(38,0) as blob_gas_used`)
- Hardcoded defaults (`'Unknown' as builder_name`)
- Chain-specific inline comments

After Phase 02, Bronze handles all packing. Gold can be a pure passthrough.

## Target State

Every Gold blocks model looks like:

```sql
{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_blocks",
    ...chain-specific config...
) }}

-- Gold layer: Production-grade blocks (incremental, direct from Bronze)
-- Column schema: {{ gold_columns('evm', 'blocks') }} -- 26 columns
-- [chain-specific notes preserved as header comments]

with bronze_blocks as (
    select * from {{ ref("bronze_<chain>_blocks") }}
    where {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
)

select
    {{ gold_columns('evm', 'blocks') }}
from bronze_blocks
where {{ build_hash_based_filter('block_number', hash_column='source_row_hash', lookback_days=lookback_days) }}
```

## Implementation

This is the same mechanical process used for transactions, events, and traces:

1. For each Gold blocks model:
   - Move inline SELECT comments to header block (preserve chain-specific notes)
   - Replace hardcoded SELECT with `{{ gold_columns('evm', 'blocks') }}`
   - Remove all NULL-padding expressions (now handled by Bronze VARIANT)
   - Remove all builder default expressions (now handled by Bronze VARIANT)
   - Preserve config, CTE, FROM, WHERE unchanged

2. Update `macros/config/gold_schema.sql`:
   - The blocks schema should already be updated (Phase 01)
   - Verify the 26-column list matches what Bronze now outputs

## Files to Modify (21 Gold blocks models)

Same chain list as Phase 02, Gold layer counterparts.

## Acceptance Criteria

- [ ] All 21 Gold blocks models use `{{ gold_columns('evm', 'blocks') }}`
- [ ] Zero NULL-padding expressions in Gold blocks models
- [ ] Zero hardcoded builder defaults in Gold blocks models
- [ ] All inline comments moved to header blocks
- [ ] Config, CTE, FROM, WHERE unchanged
- [ ] `dbt compile -s gold_ethereum_blocks` produces valid SQL with 26 columns
- [ ] `dbt compile -s gold_arbitrum_blocks` produces valid SQL with 26 columns

## Test Plan

- [ ] Compile all 21 Gold blocks models — zero errors
- [ ] Verify compiled SQL column count = 26 for a sample of chains
- [ ] Verify no remaining `null::` or `'Unknown'` expressions in Gold blocks
- [ ] Grep for `gold_columns('evm', 'blocks')` — should find 21 files, 2 occurrences each (header + SELECT)

## Documentation Updates

- [ ] Update Gold schema.yml for all 21 chains (column count change: 42 → 26)
- [ ] Gold blocks models should reference `macros/config/gold_schema.sql` as schema source of truth

## Rollout

No `--full-refresh` needed at Gold. The macro generates the same column names that Bronze now outputs. Incremental MERGE will work because:
- Unique key (`block_number`) is unchanged
- The column set changes, but `merge_exclude_columns` only lists `block_number` and `ingested_at`
- Removed columns (blob_gas_used, builder_name, etc.) will remain in the target table as stale columns until a `--full-refresh` cleans them up

**Recommendation:** Run `--full-refresh` on Gold blocks after Phase 03 to drop stale columns from the target tables. This is optional but keeps the tables clean.
