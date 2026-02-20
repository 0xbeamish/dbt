# Gold Incremental Migration: Skip Silver, Make Gold Incremental

> **Status: FULLY IMPLEMENTED** -- All phases complete as of 2026-02. All Gold models are incremental with merge strategy, reading from Bronze with hash-based change detection. This document is archived for historical reference.

## Quick Reference

**Goal:** Eliminate redundant Silver layer, make Gold incremental

**Strategy:** Disable Silver models (stub with `enabled=false`) for 11/12 models, keep Ethereum transactions Silver for genesis UNION ALL, make Gold read directly from Bronze with incremental materialization

**Timeline:** 4-5 weeks (phased rollout)

**Expected Impact:**
- ✅ Eliminate 11 redundant Silver models (33 at scale with 20 chains)
- ✅ Keep 1 Silver model (Ethereum transactions with genesis logic)
- ✅ Simpler architecture (Bronze → Gold direct for most models)
- ✅ Same or better performance
- ✅ Gold becomes true "production grade" layer (incremental table, not view)

**Future Consideration:** After 6-month observation period, consider RAW layer elimination (Phase 3)

---

## Overview

See full analysis: `documentation/analyses/MEDALLION_ARCHITECTURE_OPTIMIZATION.md`

**Current Problem:**
- Silver: Incremental table (storage + compute)
- Gold: View over Silver (zero storage, zero compute)
- Silver adds minimal value (10-15 lines of code, mostly schema selection) for 11/12 models
- Exception: Ethereum transactions Silver does UNION ALL with genesis (business logic)
- Consumers read from Gold views → point to Silver tables

**Proposed Solution:**
- Silver: Disabled (stubbed with `enabled=false`) for 11 models
- Silver: Enabled for Ethereum transactions (genesis UNION ALL)
- Gold: Incremental table reading from Bronze (for stubbed Silver models)
- Gold: View over Silver (for Ethereum transactions)
- Consumers: Read from Gold (now mix of real tables + view)
- Silver transformations: Moved to Gold where Silver is stubbed

---

## Implementation Checklist

### Phase 1: Proof of Concept (Week 1)

**Target:** `abstract_blocks` (simplest model)

#### Step 1: Backup
- [ ] Create git tag: `git tag pre-gold-incremental-migration`
- [ ] Document current row counts from Silver
- [ ] Export current dbt docs for comparison

#### Step 2: Modify Gold Model

**File:** `models/chains/evm/abstract/goldsky/gold/gold_abstract_blocks.sql`

**Changes:**
```sql
-- BEFORE:
{{ config(
    materialized="view",
    database="GOLD",
    schema="ABSTRACT"
) }}

select * from {{ ref("silver_abstract_blocks") }}

-- AFTER:
{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_blocks",
    materialized="incremental",  -- ✅ Changed from view
    unique_key="block_number",
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_date')
    ],
    merge_exclude_columns=["block_number", "ingested_at"],
    cluster_by=["block_date"],
    snowflake_warehouse='NEXTGEN_ABSTRACT_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_ABSTRACT_SMALL', 'NEXTGEN_ABSTRACT_XL')],
    database="GOLD",
    schema="ABSTRACT",
    tags=["chain:abstract", "provider:goldsky", "vm:evm", "tier:gold"]
) }}

-- Gold layer: Production-grade blocks (incremental, direct from Bronze)
-- Silver layer skipped (no enrichment needed)

with bronze_blocks as (
    select * from {{ ref("bronze_abstract_blocks") }}  -- ✅ Changed from silver to bronze
    where {{ build_date_cte_filter(
        date_column='block_date',
        lookback_days=lookback_days
    ) }}
)

select
    block_number,
    block_hash,
    block_timestamp,
    block_date,
    null::varchar(16777216) as network,
    tx_count,
    size,
    miner,
    null::varchar(16777216) as mix_hash,
    extra_data,
    parent_hash,
    gas_used,
    gas_limit,
    base_fee_per_gas,
    blob_gas_used,
    excess_blob_gas,
    difficulty,
    sha3_uncles,
    uncle_blocks,
    nonce,
    receipts_root,
    state_root,
    transactions_root,
    logs_bloom,
    parent_beacon_block_root,
    withdrawals,
    withdrawals_root,
    requests_hash,
    null::varchar(16777216) as builder_name,
    null::varchar(16777216) as builder_censors,
    null::varchar(16777216) as builder_entity,
    null::varchar(16777216) as builder_category,
    gas_used * base_fee_per_gas as block_burn,  -- ✅ Moved from Silver
    artemis_chain_id,
    chain,
    vm_type,
    source_system,
    ingested_at,
    current_timestamp::timestamp_ntz as updated_at,
    source_row_hash
from bronze_blocks
where {{ build_hash_based_filter('block_number', hash_column='source_row_hash', lookback_days=lookback_days) }}
```

**Checklist:**
- [ ] Copy incremental config from Silver model
- [ ] Change `ref("silver_abstract_blocks")` to `ref("bronze_abstract_blocks")`
- [ ] Move `block_burn` calculation from Silver to Gold
- [ ] Add all column selections from Silver
- [ ] Add tags to config
- [ ] Add lookback_days variable handling
- [ ] Add hash-based filter from Silver

#### Step 3: Disable Silver Model

**File:** `models/chains/evm/abstract/goldsky/silver/silver_abstract_blocks.sql`

**Changes:**
```sql
-- Add to top of file, before existing config
{{ config(
    enabled=false,  -- ✅ Disable model
    alias="fact_blocks_silver_DEPRECATED",
    tags=["deprecated", "silver_stub"]
) }}

-- DEPRECATED: Silver layer no longer used for this model
-- Transformations moved to Gold layer (gold_abstract_blocks.sql)
-- This file kept for reference and can be re-enabled if needed
--
-- To re-enable: Set enabled=true and update Gold to reference this model
-- Migration date: 2026-01-16
-- Migrated by: [Your Name]
-- Reason: Silver provided minimal value (only block_burn calculation)
--
-- Original SQL preserved below for reference:
-- ================================================

-- [Keep all existing Silver SQL below]
```

**Checklist:**
- [ ] Add `enabled=false` to config
- [ ] Add deprecation notice
- [ ] Keep original SQL for reference
- [ ] Document migration date and reason

#### Step 4: Test Compilation

```bash
# Test Gold model compiles
dbt compile --select gold_abstract_blocks

# Check for errors
# Common issues: Missing columns, wrong ref(), typos
```

**Checklist:**
- [ ] Compilation successful
- [ ] No SQL errors
- [ ] ref() resolves correctly

#### Step 5: Test Build (Dev)

```bash
# Full refresh to dev
dbt build --select gold_abstract_blocks --target dev --full-refresh

# Check build succeeded
# Check row counts match expectations
```

**Checklist:**
- [ ] Build successful
- [ ] Table created in DEV_GOLD.ABSTRACT.fact_blocks
- [ ] No errors in logs

#### Step 6: Validate Data

```sql
-- Compare row counts (Silver vs new Gold)
SELECT 'SILVER (OLD)' as source, count(*) as rows
FROM SILVER.ABSTRACT.fact_blocks
UNION ALL
SELECT 'GOLD (NEW)', count(*)
FROM DEV_GOLD.ABSTRACT.fact_blocks;
-- Should match!

-- Compare sample blocks
WITH silver_sample AS (
    SELECT block_number, block_hash, block_burn, gas_used, base_fee_per_gas
    FROM SILVER.ABSTRACT.fact_blocks
    WHERE block_number BETWEEN 1000000 AND 1000010
),
gold_sample AS (
    SELECT block_number, block_hash, block_burn, gas_used, base_fee_per_gas
    FROM DEV_GOLD.ABSTRACT.fact_blocks
    WHERE block_number BETWEEN 1000000 AND 1000010
)
SELECT
    s.block_number,
    s.block_hash = g.block_hash as hash_match,
    s.block_burn = g.block_burn as burn_match,
    s.gas_used = g.gas_used as gas_match,
    s.base_fee_per_gas = g.base_fee_per_gas as fee_match
FROM silver_sample s
FULL OUTER JOIN gold_sample g ON s.block_number = g.block_number;
-- All should be TRUE!

-- Check hash integrity
SELECT
    'SILVER' as source,
    md5(array_agg(block_number)::string) as data_hash
FROM (SELECT block_number FROM SILVER.ABSTRACT.fact_blocks ORDER BY block_number LIMIT 10000)
UNION ALL
SELECT
    'GOLD',
    md5(array_agg(block_number)::string)
FROM (SELECT block_number FROM DEV_GOLD.ABSTRACT.fact_blocks ORDER BY block_number LIMIT 10000);
-- Hashes should match!
```

**Checklist:**
- [ ] Row counts match Silver
- [ ] Sample data matches
- [ ] Block_burn values correct
- [ ] Hash integrity verified
- [ ] No NULL values in required columns

#### Step 7: Test Incremental Behavior

```bash
# Run 1: Full refresh
dbt build --select gold_abstract_blocks --target dev --full-refresh

# Check logs: Should say "full refresh mode"

# Run 2: Incremental
dbt build --select gold_abstract_blocks --target dev

# Check logs: Should say "incremental mode", "hash-based filter", "lookback N days"

# Verify only recent blocks processed
```

**Checklist:**
- [ ] Full refresh works
- [ ] Incremental run works
- [ ] Lookback days parameter respected
- [ ] Hash-based filter applied
- [ ] No full table scan on incremental

#### Step 8: Test Downstream (Unified)

```bash
# Verify unified model compiles
dbt compile --select fact_evm_blocks

# Build unified (should reference new Gold table)
dbt build --select fact_evm_blocks --target dev --full-refresh

# Check unified includes Abstract blocks
```

**Checklist:**
- [ ] Unified model compiles
- [ ] Unified model references Gold (not Silver)
- [ ] Abstract blocks appear in unified table
- [ ] Row counts correct

#### Step 9: Deploy to Production

```bash
# Build to prod (full refresh first time)
dbt build --select gold_abstract_blocks --target prod --full-refresh

# Verify prod table created
# Check row counts match dev

# Rebuild unified
dbt build --select fact_evm_blocks --target prod
```

**Checklist:**
- [ ] Production build successful
- [ ] GOLD.ABSTRACT.fact_blocks created
- [ ] Row counts match Silver
- [ ] Unified model works
- [ ] No errors in logs

#### Step 10: Commit Changes

```bash
git add models/chains/evm/abstract/goldsky/gold/gold_abstract_blocks.sql
git add models/chains/evm/abstract/goldsky/silver/silver_abstract_blocks.sql
git commit -m "Optimize: Make gold_abstract_blocks incremental, disable silver

- Gold now reads directly from Bronze (skip Silver)
- Silver disabled (enabled=false) with deprecation notice
- block_burn calculation moved from Silver to Gold
- All tests passing, data validated
- Row counts match previous Silver table

Benefits:
- Simpler lineage (Bronze → Gold direct)
- Fewer models to maintain
- Gold is now true production layer (incremental, not view)

Ref: MEDALLION_ARCHITECTURE_OPTIMIZATION.md
Testing: POC validated in dev, deployed to prod"
```

**Checklist:**
- [ ] Changes committed
- [ ] Commit message descriptive
- [ ] References analysis document
- [ ] Documents testing performed

---

### Phase 2: Rollout to All Abstract Models (Week 2)

Repeat Phase 1 steps for:
- [ ] `abstract_events` - Skip Silver, Gold incremental
- [ ] `abstract_transactions` - Skip Silver, Gold incremental

**Total:** 3 models (including blocks from Phase 1)

**Testing strategy:**
- Build all Abstract models together
- Validate unified fact_evm_* tables
- Check cross-model dependencies

**Note:** All Abstract models skip Silver (no special logic needed)

---

### Phase 3: Rollout to Kaia Models (Week 3)

Repeat Phase 1 steps for:
- [ ] `kaia_blocks` - Skip Silver, Gold incremental
- [ ] `kaia_events` - Skip Silver, Gold incremental
- [ ] `kaia_transactions` - Skip Silver, Gold incremental
- [ ] `kaia_traces` - Skip Silver, Gold incremental

**Total:** 4 models

**Testing strategy:**
- Similar to Abstract
- Pay attention to traces model (unique to Kaia/Ethereum)

**Note:** All Kaia models skip Silver (no special logic needed)

---

### Phase 4: Rollout to Ethereum Models (Week 4)

Apply to 3 of 4 Ethereum models:
- [ ] `ethereum_blocks` - Skip Silver, Gold incremental
- [ ] `ethereum_events` - Skip Silver, Gold incremental
- [ ] `ethereum_traces` - Skip Silver, Gold incremental

**SKIP: ethereum_transactions** - Keep Silver enabled for genesis UNION ALL

**Total:** 3 models (11 total across all phases)

**Special considerations:**
- Ethereum has builder enrichment in Bronze (already handled)
- Largest chain, most downstream consumers
- Double-check all downstream dependencies
- **Ethereum transactions:** Silver stays enabled, Gold stays view (no changes)

**Why keep ethereum_transactions Silver?**
- Silver performs genesis UNION ALL (business logic)
- Genesis block (2015-07-29) has 8,893 transactions
- Silver combines `bronze_ethereum_transactions` + `bronze_ethereum_genesis_transactions`
- This is meaningful transformation, not just schema selection

---

### Phase 5: Cleanup & Documentation (Week 5)

**Summary of changes:**
- 11 Silver models disabled/stubbed
- 1 Silver model kept (ethereum_transactions)
- 11 Gold models now incremental
- 1 Gold model remains view (ethereum_transactions)

#### Option A: Keep Silver Tables (Recommended)

**Pros:**
- Easy rollback if issues found
- Historical reference
- Minimal storage cost

**Cons:**
- Tables exist but unused (may confuse)

**Action:**
- Leave Silver tables in Snowflake
- Add comment in table describing deprecation

```sql
-- Add table comment
COMMENT ON TABLE SILVER.ABSTRACT.fact_blocks IS
'DEPRECATED: This table is no longer maintained.
Replaced by GOLD.ABSTRACT.fact_blocks (incremental).
Migration date: 2026-01-16.
Kept for historical reference and rollback capability.';
```

#### Option B: Drop Silver Tables (Aggressive)

**Pros:**
- Clean state
- No confusion
- Reclaim storage

**Cons:**
- Harder rollback
- Lose historical data

**Action:**
```sql
-- Backup first!
CREATE TABLE SILVER.ABSTRACT.fact_blocks_BACKUP_20260116
AS SELECT * FROM SILVER.ABSTRACT.fact_blocks;

-- Then drop
DROP TABLE SILVER.ABSTRACT.fact_blocks;
```

#### Update Documentation

**Files to update:**
- [ ] `models/chains/README.md` - Update architecture section
- [ ] `CLAUDE.md` - Update examples if needed
- [ ] Architecture diagrams - Remove Silver from diagrams
- [ ] Onboarding docs - Update with new pattern

**Create new docs:**
- [ ] `documentation/standards/MEDALLION_PATTERNS.md` - When to skip Silver
- [ ] Template for Bronze → Gold direct models
- [ ] Template for Bronze → Silver → Gold enriched models

#### Update dbt_project.yml (Optional)

```yaml
models:
  artemis_nextgen:
    chains:
      evm:
        abstract:
          silver:
            +enabled: false  # Disable all Abstract Silver by default
        ethereum:
          silver:
            +enabled: false  # Disable by default
            silver_ethereum_transactions:
              +enabled: true  # Override: Keep transactions Silver
        kaia:
          silver:
            +enabled: false  # Disable all Kaia Silver by default
```

**Benefit:** Prevents accidental re-enabling of Silver models

**Trade-off:** Must override in model file if re-enabling specific Silver model

**Note:** Ethereum transactions Silver explicitly enabled as exception

---

## Rollback Procedures

### During Phase 1 (POC)

**If issues found:**

```bash
# Simple git revert
git revert HEAD

# Or hard reset
git reset --hard pre-gold-incremental-migration

# Rebuild Silver/Gold
dbt build --select silver_abstract_blocks,gold_abstract_blocks --full-refresh
```

### After Deployment to Prod

**If critical issues found:**

#### Step 1: Re-enable Silver

**File:** `models/chains/evm/abstract/goldsky/silver/silver_abstract_blocks.sql`

```sql
{{ config(
    enabled=true,  -- ✅ Re-enable
    -- Remove deprecated tags
    materialized="incremental",
    ...
) }}

-- Remove deprecation notice

-- [Rest of original Silver SQL]
```

#### Step 2: Revert Gold to View

**File:** `models/chains/evm/abstract/goldsky/gold/gold_abstract_blocks.sql`

```sql
{{ config(
    materialized="view",  -- ✅ Back to view
    database="GOLD",
    schema="ABSTRACT"
) }}

-- Gold layer: Production-grade blocks (view over Silver)
select * from {{ ref("silver_abstract_blocks") }}
```

#### Step 3: Rebuild

```bash
# Rebuild Silver (incremental will catch up)
dbt build --select silver_abstract_blocks

# Rebuild Gold (view recreated)
dbt build --select gold_abstract_blocks

# Rebuild unified
dbt build --select fact_evm_blocks
```

#### Step 4: Commit Rollback

```bash
git add models/chains/evm/abstract/goldsky/gold/gold_abstract_blocks.sql
git add models/chains/evm/abstract/goldsky/silver/silver_abstract_blocks.sql
git commit -m "Rollback: Revert gold_abstract_blocks to view, re-enable silver

Reason: [Describe issue found]
- Re-enabled Silver incremental table
- Gold back to view over Silver
- [Describe what went wrong and needs investigation]

Ref: Issue #XXX"
```

---

## Validation Queries

### Row Count Validation

```sql
-- Compare all chains/tiers
SELECT
    'SILVER' as layer,
    'ABSTRACT' as chain,
    'BLOCKS' as model_type,
    count(*) as row_count
FROM SILVER.ABSTRACT.fact_blocks
UNION ALL
SELECT 'GOLD', 'ABSTRACT', 'BLOCKS', count(*)
FROM GOLD.ABSTRACT.fact_blocks
UNION ALL
SELECT 'SILVER', 'ETHEREUM', 'BLOCKS', count(*)
FROM SILVER.ETHEREUM.fact_blocks
UNION ALL
SELECT 'GOLD', 'ETHEREUM', 'BLOCKS', count(*)
FROM GOLD.ETHEREUM.fact_blocks
-- etc for all models
;
```

### Data Quality Validation

```sql
-- Check for NULLs in required columns
SELECT
    'GOLD.ABSTRACT.fact_blocks' as table_name,
    count(*) as total_rows,
    count_if(block_number IS NULL) as null_block_number,
    count_if(block_hash IS NULL) as null_block_hash,
    count_if(block_timestamp IS NULL) as null_timestamp,
    count_if(block_burn IS NULL) as null_block_burn  -- Should be 0
FROM GOLD.ABSTRACT.fact_blocks;
```

### Hash Validation

```sql
-- Compare data integrity between Silver and Gold
WITH silver_hash AS (
    SELECT
        'SILVER' as source,
        md5(array_agg(block_number ORDER BY block_number)::string) as hash
    FROM SILVER.ABSTRACT.fact_blocks
),
gold_hash AS (
    SELECT
        'GOLD' as source,
        md5(array_agg(block_number ORDER BY block_number)::string) as hash
    FROM GOLD.ABSTRACT.fact_blocks
)
SELECT
    s.hash as silver_hash,
    g.hash as gold_hash,
    s.hash = g.hash as hashes_match
FROM silver_hash s
CROSS JOIN gold_hash g;
-- hashes_match should be TRUE
```

### Performance Validation

```sql
-- Check clustering effectiveness
SELECT
    'SILVER.ABSTRACT.fact_blocks' as table_name,
    SYSTEM$CLUSTERING_INFORMATION('SILVER.ABSTRACT.fact_blocks', '(block_date)') as clustering_info
UNION ALL
SELECT
    'GOLD.ABSTRACT.fact_blocks',
    SYSTEM$CLUSTERING_INFORMATION('GOLD.ABSTRACT.fact_blocks', '(block_date)');
-- Compare clustering depth
```

---

## Common Issues & Troubleshooting

### Issue 1: Gold Model Won't Compile

**Symptom:**
```
Compilation Error in model gold_abstract_blocks
  column "block_burn" does not exist
```

**Cause:** Forgot to add `block_burn` calculation to Gold

**Fix:**
```sql
-- Add to Gold select statement
gas_used * base_fee_per_gas as block_burn,
```

### Issue 2: Unified Model Breaks

**Symptom:**
```
Model 'fact_evm_blocks' depends on 'silver_abstract_blocks' which is disabled
```

**Cause:** Unified model macro still references Silver

**Fix:** Unified model uses `build_evm_union_all_sql()` macro which references gold models by name, not silver. This should work automatically. If not, check macro references.

### Issue 3: Incremental Not Working

**Symptom:** Full refresh every run

**Cause:** Missing `is_incremental()` checks or wrong predicates

**Fix:** Verify incremental config matches Silver's original config exactly:
```sql
{{ config(
    materialized="incremental",
    unique_key="block_number",
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_date')
    ],
    ...
) }}
```

### Issue 4: Row Counts Don't Match

**Symptom:** Gold has fewer/more rows than Silver

**Cause:** Missing WHERE clause or wrong filter

**Fix:** Ensure Gold has same WHERE clause as Silver:
```sql
where {{ build_hash_based_filter('block_number', hash_column='source_row_hash', lookback_days=lookback_days) }}
```

### Issue 5: Silver Table Still Building

**Symptom:** Silver model still running despite `enabled=false`

**Cause:** Config cache or selector still including Silver

**Fix:**
```bash
# Clear dbt cache
rm -rf target/
rm -rf dbt_packages/

# Recompile
dbt compile

# Check if Silver is actually disabled
dbt ls --select silver_abstract_blocks
# Should return nothing
```

---

## Success Criteria

### Technical Metrics

- ✅ All Gold models compile successfully
- ✅ 11 Gold models build incrementally (stubbed Silver)
- ✅ 1 Gold model remains view (ethereum_transactions over Silver)
- ✅ 11 Silver models disabled (enabled=false)
- ✅ 1 Silver model enabled (ethereum_transactions)
- ✅ Row counts match previous state (± incremental window)
- ✅ Data quality checks pass (no unexpected NULLs)
- ✅ Unified models work correctly
- ✅ No errors in production builds

### Performance Metrics

- ✅ Build times similar or better (±10%)
- ✅ Query performance similar or better (Gold table vs Gold view)
- ✅ Storage usage unchanged (Silver + Gold views → Gold tables)
- ✅ Clustering effectiveness maintained

### Process Metrics

- ✅ Migration completed on schedule (5 weeks)
- ✅ Zero production incidents
- ✅ Documentation updated
- ✅ Team trained on new pattern
- ✅ Rollback procedures tested

---

## Future Considerations

### Phase 2: Observation Period (Months 2-7)

After Phase 1 (Silver optimization) is complete, observe:

**Monitor RAW layer:**
- How often do we debug RAW vs BRONZE?
- How often do provider schemas change?
- How valuable is RAW isolation in practice?
- Do we query RAW tables directly?

**Questions to answer:**
- Is Goldsky JSON extraction too complex for BRONZE?
- Would combining RAW + BRONZE create confusion?
- Is RAW providing value proportional to cost?
- Are we comfortable with 200-line BRONZE models?

### Phase 3: Optionally Eliminate RAW (Month 8+)

**Only proceed if Phase 2 validates:**
- ✅ RAW debugging is rarely needed
- ✅ Provider schemas are stable
- ✅ Team comfortable with combined extraction + transformation
- ✅ Clear consensus RAW isolation isn't worth cost

**If Phase 3 proceeds:**
- Combine RAW + BRONZE into new BRONZE
- BRONZE would: extract from sources + normalize + enrich
- Reduces 4 layers → 3 layers (RAW/BRONZE/SILVER/GOLD → BRONZE/SILVER/GOLD)
- **Major change** - requires separate migration plan

**Decision deferred:** Wait for 6-month observation period

### When to Re-Enable Silver for New Models

**Enable Silver if:**
- Complex enrichment joins required (multi-table, expensive)
- Significant business logic transformation (like genesis UNION ALL)
- Debugging checkpoint needed
- Schema evolution buffer required

**Skip Silver if:**
- Bronze already has final schema
- Only trivial transformations needed (1-2 calculations)
- No enrichment joins
- Straightforward Bronze → Gold path

**Current Example:** Ethereum transactions kept Silver for genesis UNION ALL (business logic)

### Template: Bronze → Gold (Silver Skipped)

```sql
-- gold_<chain>_<model_type>.sql
{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_<model_type>",
    materialized="incremental",
    unique_key="<unique_key>",
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, '<date_column>')
    ],
    merge_exclude_columns=["<unique_key>", "ingested_at"],
    cluster_by=["<date_column>"],
    snowflake_warehouse='NEXTGEN_<CHAIN>_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_<CHAIN>_SMALL', 'NEXTGEN_<CHAIN>_XL')],
    database="GOLD",
    schema="<CHAIN>",
    tags=["chain:<chain>", "provider:<provider>", "vm:evm", "tier:gold"]
) }}

-- Gold layer: Production-grade <model_type> (incremental, direct from Bronze)
-- Silver layer skipped (no enrichment needed)

with bronze_<model_type> as (
    select * from {{ ref("bronze_<chain>_<model_type>") }}
    where {{ build_date_cte_filter(
        date_column='<date_column>',
        lookback_days=lookback_days
    ) }}
)

select
    -- All columns from Bronze
    -- Add any simple calculations here
    *
from bronze_<model_type>
where {{ build_hash_based_filter('<unique_key>', hash_column='source_row_hash', lookback_days=lookback_days) }}
```

### Template: Bronze → Silver → Gold (Silver Active)

```sql
-- silver_<chain>_<model_type>.sql (when enrichment needed)
{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_<model_type>",
    materialized="incremental",
    unique_key="<unique_key>",
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, '<date_column>')
    ],
    ...
) }}

-- Silver layer: Enriched <model_type> (complex transformations)

with bronze_<model_type> as (
    select * from {{ ref("bronze_<chain>_<model_type>") }}
    ...
),
enrichment_source as (
    -- Complex enrichment logic here
    select ...
    from {{ ref("dim_enrichment_source") }}
    ...
)

select
    b.*,
    e.enriched_field,
    -- Complex calculations
    ...
from bronze_<model_type> b
left join enrichment_source e on ...
where ...
```

```sql
-- gold_<chain>_<model_type>.sql (view over Silver when Silver active)
{{ config(
    materialized="view",
    database="GOLD",
    schema="<CHAIN>"
) }}

-- Gold layer: Production view over enriched Silver
select * from {{ ref("silver_<chain>_<model_type>") }}
```

---

**Document Version:** 1.1
**Last Updated:** 2026-01-16
**Status:** Ready for Phase 1 Implementation
**Owner:** Data Engineering Team

**Phase Summary:**
- **Phase 1 (Weeks 1-5):** Eliminate Silver for 11/12 models ← **Current focus**
- **Phase 2 (Months 2-7):** Observe RAW layer usage patterns
- **Phase 3 (Month 8+):** Optionally eliminate RAW (decision pending)
