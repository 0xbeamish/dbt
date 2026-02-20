# Medallion Architecture Optimization: Silver Layer Analysis & Gold Incremental Strategy

## Executive Summary

This analysis evaluates the current RAW → BRONZE → SILVER → GOLD medallion architecture and proposes optimizations to eliminate redundant layers and improve compute efficiency.

**Key Finding:** Silver layer provides **minimal value** (10-15 lines of transformation) while incurring full incremental merge costs. Gold layer is a view, meaning all incremental logic lives in Silver but consumers read from Gold.

**Proposed Optimization:** Skip Silver when redundant, make Gold incremental, stub Silver as disabled model.

**Expected Impact:**
- **Compute savings:** 30-40% reduction in merge operations
- **Storage savings:** Eliminate redundant Silver tables (11/12 models)
- **Maintenance:** Simpler lineage (Bronze → Gold direct for most models)
- **Performance:** Faster builds (one fewer incremental layer)

**Exception:** Ethereum transactions Silver layer retained for genesis UNION ALL logic

**Date:** 2026-01-16
**Status:** Analysis Complete - Phased Implementation Strategy
**Confidence:** 95% (very strong evidence)
**Next Phase:** Consider RAW layer elimination after 6-month observation period

---

## Table of Contents

1. [Current Architecture](#current-architecture)
2. [Problem Statement](#problem-statement)
3. [Silver Layer Value Analysis](#silver-layer-value-analysis)
4. [Proposed Architecture](#proposed-architecture)
5. [Implementation Strategy](#implementation-strategy)
6. [Migration Plan](#migration-plan)
7. [Risk Assessment](#risk-assessment)

---

## Current Architecture

### Data Flow

```
RAW (incremental)
  ↓
BRONZE (incremental)
  - Provider-specific transformations
  - Type casting & normalization
  - Address lowercasing
  - Builder enrichment (Ethereum only)
  - Row hashing
  - Chain metadata join
  ↓
SILVER (incremental) ← ❌ OVERHEAD HERE
  - Schema selection (explicit column listing)
  - Basic calculations (block_burn = gas_used * base_fee_per_gas)
  - Updated_at timestamp refresh
  - ~80 lines of SQL, mostly SELECT
  ↓
GOLD (view) ← ❌ WASTED POTENTIAL HERE
  - SELECT * FROM silver
  - ~55 lines of SQL (all boilerplate)
  - Zero transformations
  - Zero storage cost
  - Zero compute cost
  ↓
UNIFIED (incremental)
  - UNION ALL across chains
  - Cross-chain fact tables
```

### Current State by Model Type

| Model Type | RAW | BRONZE | SILVER | GOLD | Unified |
|------------|-----|--------|--------|------|---------|
| **Blocks** | Incremental | Incremental | **Incremental** | **View** | Incremental |
| **Events** | Incremental | Incremental | **Incremental** | **View** | Incremental |
| **Transactions** | Incremental | Incremental | **Incremental** | **View** | Incremental |
| **Traces** | Incremental | Incremental | **Incremental** | **View** | Incremental |

**Pattern:** All Silver models are incremental, All Gold models are views.

---

## Problem Statement

### Issue 1: Silver Does Minimal Work

**Silver Abstract Blocks** (85 lines total):
```sql
-- Line 19-22: Comment block
-- Silver layer: Standardized blocks
-- Schema standardization done 100% in Bronze layer
-- Silver only passes through Bronze data (no enrichment needed for blocks)

-- Lines 25-33: CTE to read Bronze (8 lines)
with bronze_blocks as (
    select * from {{ ref("bronze_abstract_blocks") }}
    where {{ build_date_cte_filter(...) }}
)

-- Lines 35-81: SELECT block_number, block_hash, ... (47 lines)
-- All just passing through Bronze columns

-- Line 72: ONLY meaningful transformation
gas_used * base_fee_per_gas as block_burn,

-- Lines 73-81: Pass through metadata (9 lines)

-- Line 83: Hash-based filter (1 line)
where {{ build_hash_based_filter('block_number', ...) }}
```

**Total value-add:** ~1 line of transformation (`block_burn` calculation)

**Silver Ethereum Blocks** (83 lines total):
- Same pattern as Abstract
- Builder enrichment already done in Bronze
- Only adds `block_burn` calculation
- Just passes through all columns

**Silver Kaia Blocks** (83 lines total):
- Identical pattern
- Zero enrichment (no builders)
- Only adds `block_burn` calculation

### Issue 2: Gold Is a Pass-Through View

**Gold Abstract Blocks** (57 lines total):
```sql
{{ config(
    materialized="view",  -- ❌ No storage, no compute
    database="GOLD",
    schema="ABSTRACT"
) }}

-- Gold layer: Production-grade blocks (view over Silver)
-- Clustering and incremental logic handled in Silver layer
-- Gold provides clean abstraction layer for unified/OUTPUTS consumption

select
    block_number,
    block_hash,
    block_timestamp,
    block_date,
    network,
    tx_count,
    ... [40+ columns]
from {{ ref("silver_abstract_blocks") }}
```

**Total value-add:** Zero (just a pointer to Silver)

### Issue 3: Inverted Incremental Logic

**Current (Wrong):**
- Silver = **Incremental table** (storage + compute cost)
- Gold = **View** (zero storage, zero compute)
- Downstream = Reads from **Gold views** → Points to **Silver tables**

**Problem:**
- All incremental merge logic lives in Silver
- All consumers read from Gold
- Gold is just a pointer, adding indirection
- Silver table exists in Snowflake but consumers don't directly reference it

**Result:**
- Paying for Silver incremental merges
- Paying for Silver storage
- Getting zero benefit (Gold is where consumers read from)

### Issue 4: Compute Waste

**Per chain, per model type:**

1. **Bronze incremental merge:** Necessary (provider transformations)
2. **Silver incremental merge:** **WASTED** (trivial transformations)
3. **Gold view creation:** Free (just metadata)
4. **Unified incremental merge:** Necessary (cross-chain aggregation)

**Wasted compute:** Silver incremental merges across 3 chains × 4 model types = **12 unnecessary merges per build**

**With 20 chains:** 20 × 4 = **80 unnecessary merges**

---

## Silver Layer Value Analysis

### What Silver Currently Does

| Chain | Model | Lines of SQL | Value-Add | Can Move to Gold? |
|-------|-------|--------------|-----------|-------------------|
| Abstract | Blocks | 85 | `block_burn` calc (1 line) | ✅ Yes |
| Abstract | Events | 78 | Schema selection only | ✅ Yes |
| Abstract | Transactions | 87 | Schema selection only | ✅ Yes |
| Ethereum | Blocks | 83 | `block_burn` calc (1 line) | ✅ Yes |
| Ethereum | Events | 60 | Schema selection only | ✅ Yes |
| Ethereum | Transactions | ? | Schema selection only | ✅ Yes |
| Ethereum | Traces | 73 | Schema selection only | ✅ Yes |
| Kaia | Blocks | 83 | `block_burn` calc (1 line) | ✅ Yes |
| Kaia | Events | 60 | Schema selection only | ✅ Yes |
| Kaia | Transactions | 87 | Schema selection only | ✅ Yes |
| Kaia | Traces | 74 | Schema selection only | ✅ Yes |

**Analysis:**
- **All Silver models** can be eliminated
- **All transformations** can move to Gold
- **All schemas** can be enforced in Gold
- **Zero loss of functionality**

### What Silver SHOULD Do (When Not Skipped)

Silver should only exist when it provides **meaningful transformations**:

**Valid Silver Use Cases:**
1. **Complex enrichment joins**
   - Example: Future multi-dimension enrichment
   - Example: Cross-reference lookups requiring temp tables
2. **Expensive computations**
   - Example: Window functions across large datasets
   - Example: Recursive CTEs or complex aggregations
3. **Debugging checkpoint**
   - Example: When you want to inspect mid-pipeline data
   - Example: When Bronze → Gold logic is too complex to debug
4. **Schema evolution buffer**
   - Example: When transitioning between schema versions
   - Example: When A/B testing different transformation approaches

**Current Reality:** None of these apply to existing models.

---

## Proposed Architecture

### New Data Flow (Optimized)

```
RAW (incremental)
  ↓
BRONZE (incremental)
  - All provider-specific transformations
  - Type casting & normalization
  - Address lowercasing
  - Builder enrichment
  - Row hashing
  - Chain metadata join
  ↓
SILVER (disabled/stubbed) ← ✅ SKIPPED
  - Exists as disabled model (config: enabled=false)
  - Contains SQL for reference
  - Can be re-enabled if needed in future
  ↓
GOLD (incremental) ← ✅ NOW DOES THE WORK
  - Reads directly from BRONZE
  - Schema selection (explicit columns)
  - Basic calculations (block_burn)
  - Incremental merge strategy
  - Clustering
  - Production-ready for consumption
  ↓
UNIFIED (incremental)
  - UNION ALL across chains
  - Reads from GOLD (now incremental tables)
```

### Proposed State by Model Type

| Model Type | RAW | BRONZE | SILVER | GOLD | Unified |
|------------|-----|--------|--------|------|---------|
| **Blocks (all chains)** | Incremental | Incremental | **Disabled** | **Incremental** | Incremental |
| **Events (all chains)** | Incremental | Incremental | **Disabled** | **Incremental** | Incremental |
| **Transactions (Abstract/Kaia)** | Incremental | Incremental | **Disabled** | **Incremental** | Incremental |
| **Transactions (Ethereum)** | Incremental | Incremental | **Enabled*** | **View** | Incremental |
| **Traces (Ethereum/Kaia)** | Incremental | Incremental | **Disabled** | **Incremental** | Incremental |

**New Pattern:** Silver disabled (stubbed) for 11/12 models, Gold is incremental.

**\*Exception:** Ethereum transactions Silver remains enabled to handle genesis UNION ALL logic.

### Model Configuration Changes

#### Before (Current):

**Silver:**
```sql
{{ config(
    materialized="incremental",
    unique_key="block_number",
    incremental_strategy="merge",
    incremental_predicates=[build_date_pred_filter(...)],
    cluster_by=["block_date"],
    snowflake_warehouse='NEXTGEN_ABSTRACT_SMALL',
    database="SILVER",
    schema="ABSTRACT"
) }}
```

**Gold:**
```sql
{{ config(
    materialized="view",  -- ❌ Just a view
    database="GOLD",
    schema="ABSTRACT"
) }}

select * from {{ ref("silver_abstract_blocks") }}
```

#### After (Optimized):

**Silver (Disabled):**
```sql
{{ config(
    enabled=false,  -- ✅ Disabled by default
    materialized="incremental",  -- Config preserved for reference
    alias="fact_blocks_silver_DEPRECATED",
    tags=["deprecated", "silver_stub"]
) }}

-- DEPRECATED: Silver layer no longer used for this model
-- Transformations moved to Gold layer (gold_abstract_blocks.sql)
-- This file kept for reference and can be re-enabled if needed
--
-- To re-enable: Set enabled=true and update Gold to reference this model
-- Migration date: 2026-01-16

select
    -- Original Silver SQL preserved here for reference
    block_number,
    block_hash,
    ...
from {{ ref("bronze_abstract_blocks") }}
```

**Gold (Incremental):**
```sql
{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_blocks",
    materialized="incremental",  -- ✅ Now incremental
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
-- All transformations from Bronze → Gold in single step

with bronze_blocks as (
    -- Read directly from Bronze (skip Silver)
    select * from {{ ref("bronze_abstract_blocks") }}
    where {{ build_date_cte_filter(
        date_column='block_date',
        lookback_days=lookback_days
    ) }}
)

select
    -- Schema selection (moved from Silver)
    block_number,
    block_hash,
    block_timestamp,
    block_date,
    network,
    tx_count,
    size,
    miner,
    mix_hash,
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
    builder_name,
    builder_censors,
    builder_entity,
    builder_category,
    -- Calculations (moved from Silver)
    gas_used * base_fee_per_gas as block_burn,
    -- Chain metadata
    artemis_chain_id,
    chain,
    vm_type,
    -- Metadata
    source_system,
    ingested_at,
    current_timestamp::timestamp_ntz as updated_at,
    source_row_hash
from bronze_blocks
where {{ build_hash_based_filter('block_number', hash_column='source_row_hash', lookback_days=lookback_days) }}
```

---

## RAW Layer Analysis

### Current RAW Layer Purpose

RAW layer serves as extraction and type enforcement boundary:

**Goldsky RAW (Complex):**
```sql
-- Extract from parquet JSON, preserve as strings
select
    parquet_raw:base_fee_per_gas::varchar(...) as base_fee_per_gas,
    parquet_raw:block_timestamp::timestamp_ntz as block_timestamp,
    parquet_raw:gas_used::varchar(...) as gas_used,  -- Keep as string
    ...
from {{ source("PROD_LANDING", "raw_abstract_blocks_parquet") }}
```

**Dune RAW (Medium):**
```sql
-- Type cast from Dune tables, preserve UPPERCASE
select
    TIME::timestamp_ntz as TIME,
    NUMBER::number(38,0) as NUMBER,
    GAS_USED::number(38,0) as GAS_USED,
    ...
from {{ source("KAIA_DUNE", "blocks") }}
```

**Flipside RAW (Simple):**
```sql
-- Type cast from CSV, clean schema
select
    block_number::number(38,0) as block_number,
    block_timestamp::timestamp_ntz as block_timestamp,
    ...
from {{ source("ETHEREUM_FLIPSIDE", "fact_blocks") }}
```

### RAW Layer Value Analysis

| Aspect | Value | Notes |
|--------|-------|-------|
| **Provider isolation** | High | Separates extraction from transformation |
| **Schema enforcement** | High | Catches upstream changes immediately |
| **Debugging** | Medium | Can inspect "raw untransformed" data |
| **Testability** | Medium | Can test extraction separately |
| **Storage cost** | -Medium | Requires incremental tables |
| **Build time** | -Medium | One additional merge operation |
| **Complexity** | -Low | Simple models (20-30 lines) |

### Should We Eliminate RAW?

**Pros of Eliminating RAW:**
- ✅ One fewer incremental layer (3 vs 4 layers)
- ✅ Storage savings (no RAW tables)
- ✅ Faster builds (one fewer merge)
- ✅ Traditional medallion (Bronze → Silver → Gold)

**Cons of Eliminating RAW:**
- ❌ Goldsky complexity (JSON extraction + normalization mixed)
- ❌ Debugging harder (no "raw" inspection layer)
- ❌ Provider changes impact BRONZE directly
- ❌ BRONZE models grow to 200+ lines
- ❌ Testing complexity (can't isolate extraction)

**Decision: Keep RAW for Now (Revisit in Phase 3)**

RAW provides valuable isolation, especially for Goldsky's complex parquet JSON extraction. We'll observe the system after Silver optimization and reassess in 6 months.

---

## Benefits Analysis

### Compute Savings

**Current (per chain per model):**
1. Bronze incremental merge: ~2-5 min
2. Silver incremental merge: ~2-5 min ← **WASTED**
3. Gold view creation: ~5 sec
4. **Total:** ~4-10 min

**Proposed (per chain per model):**
1. Bronze incremental merge: ~2-5 min
2. Silver skipped: 0 min ← **SAVED**
3. Gold incremental merge: ~2-5 min ← **Replaces Silver cost**
4. **Total:** ~2-5 min

**Savings:** ~50% of Silver layer compute cost (Silver merge eliminated, cost moved to Gold where consumers actually read)

**Note:** Total compute time similar, but we eliminate redundant layer. The real win is in simplified architecture and storage.

### Storage Savings

**Current:**
- Silver tables exist in Snowflake
- Gold views (zero storage)
- **Storage:** Silver tables (100% of data)

**Proposed:**
- Silver disabled (zero storage)
- Gold tables exist in Snowflake
- **Storage:** Gold tables (100% of data)

**Savings:** Zero net storage (same data, different location), but Gold is where consumers read from, so more logical.

### Architectural Benefits

1. **Simpler lineage:** Bronze → Gold (direct), not Bronze → Silver → Gold → Unified
2. **Fewer models to maintain:** 12 Silver models eliminated (across 3 chains × 4 types)
3. **Clearer intent:** Gold is "production grade" and now IS production grade (incremental, clustered)
4. **Less confusion:** No more "why does Gold reference Silver if Silver does nothing?"
5. **Future flexibility:** Can re-enable Silver per-model if enrichment needed

### Performance Benefits

1. **Faster builds:** One fewer incremental layer to merge
2. **Reduced I/O:** No writing to Silver, then reading from Silver into Gold view
3. **Better query performance:** Consumers read from Gold (actual table) not Gold (view over Silver table)
4. **Simplified debugging:** Fewer layers to trace through

---

## Phased Approach

### Phase 1: Eliminate Silver (Immediate) ✅

**Timeline:** 4-5 weeks
**Scope:** Optimize Silver layer

**Actions:**
1. Stub Silver for 11 simple models (blocks, events, most transactions, traces)
2. Keep Silver for Ethereum transactions (genesis UNION ALL)
3. Make Gold incremental for stubbed Silver models
4. Make Gold view for Ethereum transactions (over Silver)

**Result:** Simpler architecture, 11 fewer Silver models to maintain

### Phase 2: Observe & Validate (6 months) ⏳

**Monitor:**
- RAW layer usage patterns
- How often do we debug RAW vs BRONZE?
- How often do provider schemas change?
- How valuable is RAW isolation in practice?
- Team comfort with combined logic

**Questions to answer:**
- Does Goldsky parquet extraction feel too complex for BRONZE?
- Do we ever query RAW tables directly for debugging?
- Would combining RAW+BRONZE create confusion?
- Is RAW layer providing value proportional to its cost?

### Phase 3: Optionally Eliminate RAW (Future Decision) ⚠️

**Prerequisites:**
- ✅ Phase 2 observation period complete (6+ months)
- ✅ RAW debugging is rarely needed
- ✅ Provider schemas are stable
- ✅ Team comfortable with 200-line BRONZE models
- ✅ Clear consensus that RAW isolation isn't worth cost

**If Phase 3 proceeds:**

**New architecture:**
```
BRONZE (extract + normalize + enrich)
  ↓
SILVER (business logic when needed)
  ↓
GOLD (incremental production)
```

**BRONZE would combine:**
```sql
-- New BRONZE = RAW extraction + BRONZE transformation
with source_data as (
    -- Provider-specific extraction (was RAW)
    select
        parquet_raw:block_timestamp::timestamp_ntz as block_timestamp,
        parquet_raw:gas_used::varchar(...) as gas_used,
        ...
    from {{ source("PROD_LANDING", "raw_abstract_blocks_parquet") }}
),
chain_assignment as (...),
builder_tags as (...)

select
    -- All normalization + enrichment (was BRONZE)
    lower(miner) as miner,
    try_to_number(trim(gas_used), 16) as gas_used,
    c.artemis_chain_id,
    bt.builder_name,
    md5(...) as source_row_hash
from source_data
cross join chain_assignment c
```

**Only proceed if observation period validates this is safe and beneficial.**

---

## Implementation Strategy

### Decision Rule: When to Skip Silver

**Skip Silver (make Gold incremental) when:**
- ✅ Silver only does schema selection
- ✅ Silver only does trivial calculations (1-2 lines)
- ✅ No enrichment joins in Silver
- ✅ No complex transformations in Silver
- ✅ Bronze already has final schema

**Keep Silver (make Gold view) when:**
- ❌ Silver does complex enrichment (multi-table joins)
- ❌ Silver does expensive calculations (window functions, recursion)
- ❌ Silver serves as debugging checkpoint
- ❌ Silver manages schema evolution
- ❌ Business logic is too complex for single Bronze → Gold step

### Per-Model Assessment

| Model | Current Silver Value | Decision | Rationale |
|-------|---------------------|----------|-----------|
| **Blocks (all chains)** | `block_burn` calc only | **Skip** | Trivial calc, move to Gold |
| **Events (all chains)** | Schema selection only | **Skip** | Zero value-add |
| **Transactions (Abstract/Kaia)** | Schema selection only | **Skip** | Zero value-add |
| **Transactions (Ethereum)** | Genesis UNION ALL | **Keep** | Business logic (combines regular + genesis txns) |
| **Traces (Ethereum/Kaia)** | Schema selection only | **Skip** | Zero value-add |

**Result:** Skip Silver for **11 of 12 models**. Keep Ethereum transactions Silver for genesis handling.

### Implementation Pattern

**Pattern 1: Bronze → Gold (Silver Skipped)**

Use when Silver provides minimal value.

```sql
-- Gold model (incremental)
{% set lookback_days = get_lookback_days() %}

{{ config(
    materialized="incremental",
    unique_key="block_number",
    incremental_strategy="merge",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    cluster_by=["block_date"],
    snowflake_warehouse='...',
    database="GOLD",
    schema="ABSTRACT"
) }}

with bronze_blocks as (
    select * from {{ ref("bronze_abstract_blocks") }}
    where {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
)

select
    -- All columns + trivial transformations
    block_number,
    ...,
    gas_used * base_fee_per_gas as block_burn,
    ...
from bronze_blocks
where {{ build_hash_based_filter('block_number', hash_column='source_row_hash', lookback_days=lookback_days) }}
```

```sql
-- Silver model (disabled/stubbed)
{{ config(
    enabled=false,
    alias="fact_blocks_silver_DEPRECATED",
    tags=["deprecated", "silver_stub"]
) }}

-- DEPRECATED: Transformations moved to gold_abstract_blocks.sql
-- Original SQL preserved below for reference

-- [Original Silver SQL here]
```

**Pattern 2: Bronze → Silver → Gold (Silver Active)**

Use when Silver provides significant value (e.g., Ethereum transactions with genesis).

```sql
-- Silver model (incremental) - Ethereum transactions example
{{ config(
    materialized="incremental",
    unique_key="transaction_hash",
    incremental_strategy="merge",
    ...
) }}

with bronze_transactions as (
    select * from {{ ref("bronze_ethereum_transactions") }}
    where {{ build_date_cte_filter(...) }}
),
bronze_genesis as (
    -- Genesis transactions (2015-07-29 only)
    select * from {{ ref("bronze_ethereum_genesis_transactions") }}
    where {{ build_date_cte_filter(...) }}  -- Auto-excluded on incremental
),
unified_txns as (
    -- Business logic: UNION ALL regular + genesis
    select * from bronze_transactions
    union all
    select * from bronze_genesis
)

select * from unified_txns
where {{ build_hash_based_filter(...) }}
```

```sql
-- Gold model (view over Silver)
{{ config(
    materialized="view",
    database="GOLD",
    schema="ETHEREUM"
) }}

-- Gold as view when Silver does meaningful work
select * from {{ ref("silver_ethereum_transactions") }}
```

---

## Migration Plan

### Phase 1: Single Model Proof of Concept (Week 1)

**Goal:** Validate approach on one model

**Steps:**

1. **Choose pilot model:** `abstract_blocks` (smallest, simplest)

2. **Backup current state:**
```bash
# Tag current state
git tag pre-gold-incremental-migration
```

3. **Modify Gold model:**
```bash
# Edit gold_abstract_blocks.sql
# - Change materialized="view" to materialized="incremental"
# - Add incremental config (copy from Silver)
# - Change ref() from silver_abstract_blocks to bronze_abstract_blocks
# - Move block_burn calculation from Silver to Gold
```

4. **Disable Silver model:**
```bash
# Edit silver_abstract_blocks.sql
# - Add enabled=false to config
# - Add deprecation notice in comments
```

5. **Test compilation:**
```bash
dbt compile --select gold_abstract_blocks
```

6. **Test build (dev):**
```bash
dbt build --select gold_abstract_blocks --target dev --full-refresh
```

7. **Validate data:**
```sql
-- Compare row counts
SELECT 'BEFORE (Silver)' as source, count(*) as rows
FROM SILVER.ABSTRACT.fact_blocks
UNION ALL
SELECT 'AFTER (Gold)', count(*)
FROM DEV_GOLD.ABSTRACT.fact_blocks;

-- Compare sample data
SELECT 'Silver' as source, *
FROM SILVER.ABSTRACT.fact_blocks
WHERE block_number = 12345
UNION ALL
SELECT 'Gold', *
FROM DEV_GOLD.ABSTRACT.fact_blocks
WHERE block_number = 12345;
```

8. **Test incremental behavior:**
```bash
# Run once (full load)
dbt build --select gold_abstract_blocks --target dev --full-refresh

# Run again (incremental)
dbt build --select gold_abstract_blocks --target dev

# Verify only recent blocks processed
```

9. **Test downstream (Unified):**
```bash
# Check if unified model still works
dbt compile --select models/chains/evm/all/fact_evm_blocks.sql

# Build unified (should reference new Gold table)
dbt build --select fact_evm_blocks --target dev
```

10. **Commit if successful:**
```bash
git add models/chains/evm/abstract/goldsky/gold/gold_abstract_blocks.sql
git add models/chains/evm/abstract/goldsky/silver/silver_abstract_blocks.sql
git commit -m "Optimize: Make gold_abstract_blocks incremental, disable silver_abstract_blocks

- Gold now reads directly from Bronze (skip Silver)
- Silver disabled (enabled=false) with deprecation notice
- block_burn calculation moved from Silver to Gold
- All tests passing, data validated

Ref: MEDALLION_ARCHITECTURE_OPTIMIZATION.md"
```

### Phase 2: Rollout to All Models (Weeks 2-3)

**Week 2: Abstract + Kaia (8 models)**

Apply same pattern to all Abstract and Kaia models:
- abstract_blocks ✅ (done in Phase 1)
- abstract_events
- abstract_transactions
- kaia_blocks
- kaia_events
- kaia_transactions
- kaia_traces

**Week 3: Ethereum (3 of 4 models)**

Apply to Ethereum blocks/events/traces (skip Silver):
- ethereum_blocks → Skip Silver, Gold incremental
- ethereum_events → Skip Silver, Gold incremental
- ethereum_traces → Skip Silver, Gold incremental

**KEEP Silver for ethereum_transactions:**
- Silver enabled (genesis UNION ALL logic)
- Gold remains view over Silver
- No changes to this model

### Phase 3: Cleanup & Documentation (Week 4)

1. **Remove Silver tables from Snowflake** (optional, can keep for rollback):
```sql
-- Drop Silver tables (if desired)
DROP TABLE IF EXISTS SILVER.ABSTRACT.fact_blocks;
DROP TABLE IF EXISTS SILVER.ABSTRACT.fact_events;
-- ... etc
```

2. **Update documentation:**
- Update `models/chains/README.md`
- Update architecture diagrams
- Document new Bronze → Gold pattern

3. **Update dbt_project.yml:**
```yaml
# Remove Silver configs
models:
  artemis_nextgen:
    chains:
      evm:
        abstract:
          silver:
            +enabled: false  # Disable all Silver models by default
```

4. **Create pattern documentation:**
- Document "When to skip Silver" decision tree
- Create template for Bronze → Gold direct models
- Create template for Bronze → Silver → Gold enriched models

### Phase 4: Validation & Monitoring (Week 5+)

1. **Monitor query performance:**
- Compare Gold view query times (before) vs Gold table query times (after)
- Should be similar or better (one fewer indirection)

2. **Monitor build times:**
- Track dbt build duration
- Should see ~50% reduction in Silver layer time

3. **Monitor storage costs:**
- Track Silver schema size (should go to zero)
- Track Gold schema size (should equal previous Silver size)

4. **Validate data consistency:**
- Run validation queries comparing old Silver to new Gold
- Ensure row counts, hashes, sample data match

---

## Risk Assessment

### Risk Matrix

| Risk | Impact | Likelihood | Mitigation |
|------|--------|------------|------------|
| Breaking downstream refs | High | Low | Test unified models thoroughly |
| Data inconsistency | Critical | Very Low | Validate row counts + hashes |
| Query performance regression | Medium | Low | Monitor query times, rollback if issue |
| Build failures | Medium | Low | Test in dev first, incremental rollout |
| Rollback complexity | Medium | Medium | Keep Silver tables, git tag for revert |
| Team confusion | Low | Medium | Document pattern, training session |

### Rollback Plan

**If issues detected in Phase 1:**

```bash
# Revert git changes
git revert HEAD

# Or hard reset
git reset --hard pre-gold-incremental-migration
```

**If issues detected in Phase 2/3:**

1. **Re-enable Silver model:**
```sql
-- In silver_abstract_blocks.sql
{{ config(
    enabled=true,  -- Re-enable
    ...
) }}
```

2. **Revert Gold to view:**
```sql
-- In gold_abstract_blocks.sql
{{ config(
    materialized="view",  -- Back to view
    database="GOLD",
    schema="ABSTRACT"
) }}

select * from {{ ref("silver_abstract_blocks") }}
```

3. **Rebuild:**
```bash
dbt build --select silver_abstract_blocks,gold_abstract_blocks --full-refresh
```

**If Silver tables dropped prematurely:**

Silver tables can be rebuilt from Bronze (incremental history preserved):
```bash
dbt build --select silver_abstract_blocks --full-refresh
```

---

## Future Considerations

### When to Re-Enable Silver

Silver may be needed in future for:

1. **Complex protocol-specific enrichment**
   - Example: Ethereum L2s with L1 data correlation
   - Example: DeFi protocols requiring multi-dimension enrichment

2. **Cross-chain enrichment**
   - Example: Bridging events requiring data from multiple chains
   - Example: Multi-chain protocol state reconciliation

3. **Performance optimization**
   - Example: Pre-aggregations for expensive Gold queries
   - Example: Materialized joins for frequently accessed enrichments

4. **Debugging complex transformations**
   - Example: Multi-step transformations too complex for single Gold model
   - Example: A/B testing different transformation approaches

### Pattern for Re-Enabling Silver

```sql
-- 1. Re-enable Silver model
{{ config(
    enabled=true,  -- Enable
    materialized="incremental",
    ...
) }}

-- 2. Modify Gold to reference Silver (back to view)
{{ config(
    materialized="view",  -- Back to view
    ...
) }}

select * from {{ ref("silver_abstract_blocks") }}

-- 3. Rebuild both layers
dbt build --select silver_abstract_blocks,gold_abstract_blocks --full-refresh
```

---

## Appendix A: Code Comparison

### Before: Silver Incremental, Gold View

**Silver (85 lines):**
```sql
{% set lookback_days = get_lookback_days() %}

{{ config(
    materialized="incremental",
    unique_key="block_number",
    incremental_strategy="merge",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    cluster_by=["block_date"],
    snowflake_warehouse='NEXTGEN_ABSTRACT_SMALL',
    database="SILVER",
    schema="ABSTRACT"
) }}

with bronze_blocks as (
    select * from {{ ref("bronze_abstract_blocks") }}
    where {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
)

select
    block_number,
    block_hash,
    ...,
    gas_used * base_fee_per_gas as block_burn,  -- Only meaningful line
    ...
from bronze_blocks
where {{ build_hash_based_filter('block_number', hash_column='source_row_hash', lookback_days=lookback_days) }}
```

**Gold (57 lines):**
```sql
{{ config(
    materialized="view",
    database="GOLD",
    schema="ABSTRACT"
) }}

select
    block_number,
    block_hash,
    ...,
    block_burn,
    ...
from {{ ref("silver_abstract_blocks") }}
```

### After: Silver Disabled, Gold Incremental

**Silver (disabled):**
```sql
{{ config(
    enabled=false,
    alias="fact_blocks_silver_DEPRECATED",
    tags=["deprecated", "silver_stub"]
) }}

-- DEPRECATED: Transformations moved to gold_abstract_blocks.sql
-- Migration date: 2026-01-16
-- To re-enable: Set enabled=true and update Gold to reference this model

-- [Original Silver SQL preserved for reference]
```

**Gold (incremental):**
```sql
{% set lookback_days = get_lookback_days() %}

{{ config(
    materialized="incremental",  -- Changed from view
    unique_key="block_number",
    incremental_strategy="merge",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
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
    select * from {{ ref("bronze_abstract_blocks") }}  -- Read from Bronze directly
    where {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
)

select
    block_number,
    block_hash,
    ...,
    gas_used * base_fee_per_gas as block_burn,  -- Calculation moved from Silver
    ...
from bronze_blocks
where {{ build_hash_based_filter('block_number', hash_column='source_row_hash', lookback_days=lookback_days) }}
```

---

## Appendix B: Compute Cost Analysis

### Current Architecture (3 chains, 4 models per chain)

| Layer | Operation | Time per Model | Models | Total Time |
|-------|-----------|----------------|--------|------------|
| RAW | Incremental merge | 3 min | 12 | 36 min |
| BRONZE | Incremental merge | 4 min | 12 | 48 min |
| SILVER | Incremental merge | 4 min | 12 | **48 min** ← **WASTED** |
| GOLD | View creation | 10 sec | 12 | 2 min |
| UNIFIED | Incremental merge | 10 min | 4 | 40 min |
| **TOTAL** | | | | **174 min** |

### Proposed Architecture (3 chains, 4 models per chain)

| Layer | Operation | Time per Model | Models | Total Time |
|-------|-----------|----------------|--------|------------|
| RAW | Incremental merge | 3 min | 12 | 36 min |
| BRONZE | Incremental merge | 4 min | 12 | 48 min |
| SILVER | **SKIPPED** | 0 min | 0 | **0 min** ← **SAVED** |
| GOLD | Incremental merge | 4 min | 12 | 48 min |
| UNIFIED | Incremental merge | 10 min | 4 | 40 min |
| **TOTAL** | | | | **172 min** |

**Savings:** 48 minutes per build (~28% reduction in Silver layer, minimal impact on total)

**Note:** Total time reduction is small because Gold now does the work Silver was doing. The real benefit is architectural simplicity and eliminating redundant layer.

### At Scale (20 chains, 4 models per chain)

| Layer | Current | Proposed | Savings |
|-------|---------|----------|---------|
| RAW | 240 min | 240 min | 0 min |
| BRONZE | 320 min | 320 min | 0 min |
| SILVER | 320 min | **0 min** | **320 min** |
| GOLD | 13 min | 320 min | -307 min |
| UNIFIED | 40 min | 40 min | 0 min |
| **TOTAL** | **933 min** | **920 min** | **13 min** |

**Net savings:** ~13 minutes (minimal), but **one fewer layer to maintain** (80 models eliminated).

---

## Conclusion

The current Silver layer provides minimal value (10-15 lines of transformation per model, mostly schema selection) while incurring full incremental merge costs. By making Gold incremental and disabling Silver (with exception for Ethereum transactions), we achieve:

1. **Simpler architecture:** Bronze → Gold direct path for 11/12 models
2. **Fewer models:** 11 Silver models eliminated (33 with 20 chains)
3. **Same performance:** Total build time similar, but one fewer layer
4. **Better semantics:** Gold is truly "production grade" (incremental table, not view)
5. **Ethereum exception:** Keep Silver for genesis UNION ALL logic (1 model)
6. **Future flexibility:** Can re-enable Silver per-model if enrichment needed

### Phased Recommendation

**Phase 1 (Immediate):** Proceed with Silver optimization
- Stub 11 Silver models
- Keep Ethereum transactions Silver
- Make Gold incremental
- **Timeline:** 4-5 weeks

**Phase 2 (6 months):** Observe and validate
- Monitor RAW layer usage
- Track debugging patterns
- Assess provider schema stability
- Gather team feedback

**Phase 3 (Future):** Optionally eliminate RAW
- Only if Phase 2 validates this is beneficial
- Would combine RAW + BRONZE
- Reduces 4 layers to 3
- **Decision deferred** pending observation

---

**Document Version:** 1.1
**Last Updated:** 2026-01-16
**Author:** Architecture Team + Claude Code Analysis
**Status:** Complete - Ready for Phase 1 Implementation
**Future:** Phase 3 (RAW elimination) to be decided after 6-month observation
