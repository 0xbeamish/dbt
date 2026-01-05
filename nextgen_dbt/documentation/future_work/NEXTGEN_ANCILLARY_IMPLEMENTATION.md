# NextGen Ancillary Implementation Plan

## Overview

This document outlines the implementation plan for bringing **contract discovery** and **ancillary dimension tables** into the NextGen DBT architecture, based on patterns from the legacy flow (see `LEGACY_ANCILLARY_FLOW.md`).

**Goals:**
1. ✅ Maintain clean layer separation (core data in GOLD, enrichment in OUTPUT)
2. ✅ Support multi-chain expansion (Ethereum → Base, Arbitrum, etc.)
3. ✅ Reuse patterns across EVM chains
4. ✅ Eliminate address normalization overhead in joins
5. ✅ Provide seamless migration path from legacy

---

## Current State

### Existing NextGen Components

#### 1. Contract Discovery Macro (Already Exists)

**Location:** `/Users/chris/Projects/dbt/nextgen_dbt/macros/utils/contract_discovery.sql`

**Name:** `distinct_contract_addresses(chain)`

**Code:**
```sql
{% macro distinct_contract_addresses(chain) %}
    select min(block_timestamp) as block_timestamp, to_address as contract_address, min(type) as type
    from
    {% if chain == "ethereum" %}
        {{ source('ETHEREUM_FLIPSIDE', 'fact_traces') }}
    {% elif chain == "arbitrum" %}
        {{ source('ARBITRUM_FLIPSIDE', 'fact_traces') }}
    -- ... other chains
    {% endif %}
    where type in ('CREATE', 'CREATE2')
        and contract_address is not null
        {% if is_incremental() %}
            and block_timestamp >= (select dateadd('day', -3, max(block_timestamp)) from {{ this }})
        {% endif %}
    group by contract_address
{% endmacro %}
```

**Status:** ✅ Ready to use (matches legacy functionality)

#### 2. Ancillary Dimension Tables (Disabled Stubs)

**Location:** `/Users/chris/Projects/dbt/nextgen_dbt/models/chains/evm/ethereum/ancillary/`

**Files:**
1. `dim_ethereum_contract_addresses.sql` - Contract discovery model
2. `dim_ethereum_builder_tags.sql` - MEV builder metadata

**Status:** 🔴 Both have `enabled=false` config

---

## Implementation Plan

### Phase 1: Enable Contract Discovery (Immediate)

**Goal:** Enable basic contract discovery for Ethereum

#### Step 1.1: Enable & Test Contract Addresses Model

**File:** `models/chains/evm/ethereum/ancillary/dim_ethereum_contract_addresses.sql`

**Changes Required:**
1. Change `enabled=false` to `enabled=true`
2. Update to use NextGen source (unified traces instead of Flipside directly)
3. Update incremental strategy to chain-aware pattern
4. Add proper clustering

**Updated Model:**
```sql
{{ config(
    alias="dim_ethereum_contract_addresses",
    materialized="incremental",
    unique_key=["contract_address", "artemis_chain_id"],
    incremental_strategy="merge",
    merge_exclude_columns=["contract_address", "artemis_chain_id", "ingested_at"],
    cluster_by=["artemis_chain_id", "block_date"],
    snowflake_warehouse="NEXT_GEN_SM",
    database="GOLD",
    schema="ETHEREUM",
    enabled=true
) }}

-- ANCILLARY: Contract discovery for Ethereum-specific enrichment
-- Phase 2: Used for address labeling, contract analytics
-- Sources from NextGen unified traces (not Flipside directly)

with ethereum_chain_metadata as (
    select artemis_chain_id, chain
    from {{ ref("gold_chains_metadata") }}
    where chain = 'ethereum' and is_current = true
),

contract_deployments as (
    select
        t.block_timestamp,
        t.block_date,
        t.to_address as contract_address,
        t.type as deployment_type,
        t.artemis_chain_id,
        t.vm_type
    from {{ ref("fact_evm_traces") }} t
    inner join ethereum_chain_metadata c
        on t.artemis_chain_id = c.artemis_chain_id
    where t.type in ('CREATE', 'CREATE2')
        and t.to_address is not null  -- Failed deploys have null address
        {% if is_incremental() %}
            and t.block_date >= dateadd(day, -3, current_date())
        {% endif %}
),

first_deployment_per_contract as (
    select
        contract_address,
        artemis_chain_id,
        vm_type,
        min(block_timestamp) as first_deployment_timestamp,
        min(block_date) as first_deployment_date,
        min(deployment_type) as deployment_type  -- Prefer CREATE over CREATE2 if both exist
    from contract_deployments
    group by contract_address, artemis_chain_id, vm_type
),

normalized_and_hashed as (
    select
        first_deployment_timestamp as block_timestamp,
        first_deployment_date as block_date,
        contract_address,  -- Already lowercase from traces
        deployment_type,
        artemis_chain_id,
        vm_type,
        -- Metadata
        'ethereum_traces' as source_system,
        current_timestamp::timestamp_ntz as ingested_at,
        current_timestamp::timestamp_ntz as updated_at,
        -- Row hash
        md5(concat_ws('|',
            coalesce(contract_address, ''),
            coalesce(deployment_type, ''),
            coalesce(block_timestamp::varchar, '')
        )) as source_row_hash
    from first_deployment_per_contract
)

select * from normalized_and_hashed
{% if is_incremental() %}
    where (contract_address, artemis_chain_id, source_row_hash) not in (
        select contract_address, artemis_chain_id, source_row_hash
        from {{ this }}
        where block_date >= dateadd(day, -3, current_date())
    )
{% endif %}
```

**Key Improvements Over Legacy:**
- ✅ Sources from **unified fact_evm_traces** (not Flipside directly)
- ✅ Uses **artemis_chain_id** for multi-chain support
- ✅ Addresses already normalized in traces (no `lower()` needed)
- ✅ Includes `block_date` for clustering
- ✅ Hash-based change detection
- ✅ Preserves `ingested_at` timestamp

**Output Schema:**
| Column | Type | Description |
|--------|------|-------------|
| `block_timestamp` | TIMESTAMP_NTZ | First deployment timestamp |
| `block_date` | DATE | First deployment date |
| `contract_address` | VARCHAR | Contract address (lowercase) |
| `deployment_type` | VARCHAR | 'CREATE' or 'CREATE2' |
| `artemis_chain_id` | VARCHAR | Immutable chain ID |
| `vm_type` | VARCHAR | 'evm' |
| `source_system` | VARCHAR | 'ethereum_traces' |
| `ingested_at` | TIMESTAMP_NTZ | First ingestion time |
| `updated_at` | TIMESTAMP_NTZ | Last update time |
| `source_row_hash` | VARCHAR | Content hash |

**Testing:**
```bash
# Full refresh
dbt run --select dim_ethereum_contract_addresses --full-refresh

# Test incremental
dbt run --select dim_ethereum_contract_addresses

# Validate
select count(*), count(distinct contract_address), min(block_date), max(block_date)
from GOLD.ETHEREUM.dim_ethereum_contract_addresses
```

#### Step 1.2: Enable & Test Builder Tags Model

**File:** `models/chains/evm/ethereum/ancillary/dim_ethereum_builder_tags.sql`

**Changes Required:**
1. Change `enabled=false` to `enabled=true`
2. Add `artemis_chain_id` column
3. Update to pull from `dim_chains` for chain metadata
4. Addresses already lowercase (no normalization needed)

**Updated Model:**
```sql
{{ config(
    alias="dim_ethereum_builder_tags",
    materialized="table",
    snowflake_warehouse="NEXT_GEN_SM",
    database="GOLD",
    schema="ETHEREUM",
    enabled=true
) }}

-- ANCILLARY: MEV builder tags for Ethereum block enrichment
-- Phase 2: Used by OUTPUT layer fact_ethereum_blocks_enriched
-- References: dim_chains for artemis_chain_id
-- Static reference data with address normalization

with ethereum_chain_metadata as (
    select artemis_chain_id, chain
    from {{ ref("gold_chains_metadata") }}
    where chain = 'ethereum' and is_current = true
),

builder_data as (
    select
        name,
        lower(address) as address,  -- Ensure lowercase
        censors,
        entity,
        category
    from (
        values
            ('rsync-builder', '0x1f9090aaE28b8a3dCeaDf281B0F12828e676c326', 'Censoring', 'rsync-builder', 'MEV Builder'),
            ('Flashbots: Builder', '0xDAFEA492D9c6733ae3d56b7Ed1ADB60692c98Bc5', 'Censoring', 'Flashbots', 'MEV Builder'),
            ('Eden Network: Builder', '0xAAB27b150451726EC7738aa1d0A94505c8729bd1', 'Censoring', 'Eden Network', 'MEV Builder'),
            ('beaverbuild', '0x95222290DD7278Aa3Ddd389Cc1E1d165CC4BAfe5', 'Semi-Censoring', 'beaverbuild', 'MEV Builder'),
            ('builder0x69', '0x690b9a9e9aa1c9db991c7721a92d351db4fac990', 'Semi-Censoring', 'builder0x69', 'MEV Builder')
    ) as t(name, address, censors, entity, category)
)

select
    b.name,
    b.address,
    b.censors,
    b.entity,
    b.category,
    c.artemis_chain_id,
    c.chain
from builder_data b
cross join ethereum_chain_metadata c
```

**Key Improvements Over Legacy:**
- ✅ Includes **artemis_chain_id** for joins
- ✅ Addresses already normalized (lowercase)
- ✅ Ready for multi-chain expansion (just change WHERE clause)
- ✅ Sources chain metadata from `dim_chains`

**Output Schema:**
| Column | Type | Description |
|--------|------|-------------|
| `name` | VARCHAR | Builder name |
| `address` | VARCHAR | Builder fee recipient (lowercase) |
| `censors` | VARCHAR | 'Censoring', 'Semi-Censoring' |
| `entity` | VARCHAR | Entity name |
| `category` | VARCHAR | 'MEV Builder' |
| `artemis_chain_id` | VARCHAR | Immutable chain ID |
| `chain` | VARCHAR | 'ethereum' |

**Testing:**
```bash
dbt run --select dim_ethereum_builder_tags

# Validate
select count(*), artemis_chain_id, chain
from GOLD.ETHEREUM.dim_ethereum_builder_tags
group by artemis_chain_id, chain
```

---

### Phase 2: Create OUTPUT Layer for Enriched Tables (Next)

**Goal:** Move block enrichment to OUTPUT layer (not core GOLD layer)

#### Step 2.1: Create OUTPUT Layer Structure

**New Folder:** `models/outputs/chain_derived/evm/ethereum/`

**Rationale:**
- Core GOLD tables (fact_evm_blocks) remain generic
- Ethereum-specific enrichment lives in OUTPUT layer
- Follows medallion architecture: RAW → BRONZE → SILVER → GOLD → **OUTPUT**

#### Step 2.2: Create Enriched Blocks Model

**File:** `models/outputs/chain_derived/evm/ethereum/fact_ethereum_blocks_enriched.sql`

**Purpose:** Add MEV builder metadata to blocks

**Code:**
```sql
{{ config(
    alias="fact_ethereum_blocks_enriched",
    materialized="incremental",
    unique_key=["block_number", "artemis_chain_id"],
    incremental_strategy="merge",
    merge_exclude_columns=["block_number", "artemis_chain_id", "ingested_at"],
    cluster_by=["artemis_chain_id", "block_date"],
    snowflake_warehouse="NEXT_GEN_SM",
    database="OUTPUT",
    schema="ETHEREUM"
) }}

-- OUTPUT: Ethereum blocks enriched with MEV builder metadata
-- Sources: gold_ethereum_blocks + dim_ethereum_builder_tags
-- Adds: builder_name, censors, entity, category columns

with ethereum_chain_metadata as (
    select artemis_chain_id
    from {{ ref("gold_chains_metadata") }}
    where chain = 'ethereum' and is_current = true
),

ethereum_blocks as (
    select b.*
    from {{ ref("gold_ethereum_blocks") }} b
    inner join ethereum_chain_metadata c
        on b.artemis_chain_id = c.artemis_chain_id
    {% if is_incremental() %}
        where b.block_date >= dateadd(day, -3, current_date())
    {% endif %}
),

enriched_blocks as (
    select
        b.*,
        -- Builder enrichment (LEFT JOIN preserves all blocks)
        coalesce(t.name, 'Unknown') as builder_name,
        coalesce(t.censors, 'Non-Censoring') as censors,
        coalesce(t.entity, 'Unknown') as entity,
        coalesce(t.category, 'Block Proposer') as category,
        -- Computed fields
        b.gas_used * b.base_fee_per_gas as block_burn
    from ethereum_blocks b
    left join {{ ref("dim_ethereum_builder_tags") }} t
        on b.miner = t.address  -- Both already lowercase
        and b.artemis_chain_id = t.artemis_chain_id
)

select * from enriched_blocks
{% if is_incremental() %}
    where (block_number, artemis_chain_id) not in (
        select block_number, artemis_chain_id
        from {{ this }}
        where block_date >= dateadd(day, -3, current_date())
    )
{% endif %}
```

**Key Features:**
- ✅ **Separate OUTPUT layer** (not mixed with core blocks)
- ✅ **No LOWER() functions** (addresses pre-normalized)
- ✅ **artemis_chain_id in join** (multi-chain ready)
- ✅ **COALESCE for defaults** (handles unknown builders)
- ✅ **LEFT JOIN** (preserves all blocks)

**Output Schema:**
- All columns from `gold_ethereum_blocks`
- Plus enrichment columns:
  - `builder_name` VARCHAR
  - `censors` VARCHAR
  - `entity` VARCHAR
  - `category` VARCHAR
  - `block_burn` NUMBER

#### Step 2.3: Create Contract Deployment Metrics

**File:** `models/outputs/chain_derived/evm/ethereum/fact_ethereum_contract_deployments.sql`

**Purpose:** Weekly contract deployment metrics

**Code:**
```sql
{{ config(
    alias="fact_ethereum_contract_deployments",
    materialized="incremental",
    unique_key=["week_start_date", "artemis_chain_id"],
    incremental_strategy="merge",
    snowflake_warehouse="NEXT_GEN_SM",
    database="OUTPUT",
    schema="ETHEREUM"
) }}

-- OUTPUT: Weekly Ethereum contract deployment metrics
-- Sources: fact_evm_traces (CREATE/CREATE2 traces)
-- Aggregates: unique deployers, total contracts deployed per week

with ethereum_chain_metadata as (
    select artemis_chain_id, chain
    from {{ ref("gold_chains_metadata") }}
    where chain = 'ethereum' and is_current = true
),

contract_deployments as (
    select
        date_trunc('week', t.block_timestamp) as week_start_date,
        t.from_address as deployer_address,
        t.artemis_chain_id,
        t.vm_type
    from {{ ref("fact_evm_traces") }} t
    inner join ethereum_chain_metadata c
        on t.artemis_chain_id = c.artemis_chain_id
    where t.type in ('CREATE', 'CREATE2')
        and t.to_address is not null  -- Successful deployments only
        {% if is_incremental() %}
            and date_trunc('week', t.block_timestamp) >= (
                select max(week_start_date) from {{ this }}
            )
        {% endif %}
),

weekly_metrics as (
    select
        week_start_date,
        artemis_chain_id,
        vm_type,
        count(distinct deployer_address) as unique_deployers,
        count(*) as contracts_deployed
    from contract_deployments
    group by week_start_date, artemis_chain_id, vm_type
)

select
    week_start_date,
    artemis_chain_id,
    vm_type,
    unique_deployers,
    contracts_deployed,
    'ethereum_traces' as source_system,
    current_timestamp::timestamp_ntz as updated_at
from weekly_metrics
order by week_start_date desc
```

**Output Schema:**
| Column | Type | Description |
|--------|------|-------------|
| `week_start_date` | DATE | Week start (Monday) |
| `artemis_chain_id` | VARCHAR | Immutable chain ID |
| `vm_type` | VARCHAR | 'evm' |
| `unique_deployers` | INTEGER | Unique deployer addresses |
| `contracts_deployed` | INTEGER | Total contracts deployed |
| `source_system` | VARCHAR | 'ethereum_traces' |
| `updated_at` | TIMESTAMP_NTZ | Last update time |

---

### Phase 3: Multi-Chain Expansion (Future)

**Goal:** Extend contract discovery and enrichment to all EVM chains

#### Step 3.1: Generalize Contract Addresses to All EVM Chains

**File:** `models/chains/evm/all/dim_evm_contract_addresses.sql`

**Purpose:** Unified contract discovery across all EVM chains

**Code Pattern:**
```sql
{{ config(
    alias="dim_evm_contract_addresses",
    materialized="incremental",
    unique_key=["contract_address", "artemis_chain_id"],
    database="GOLD",
    schema="EVM"
) }}

-- Cross-chain EVM contract discovery
-- Sources from fact_evm_traces (already unified)

with contract_deployments as (
    select
        block_timestamp,
        block_date,
        to_address as contract_address,
        type as deployment_type,
        artemis_chain_id,
        vm_type
    from {{ ref("fact_evm_traces") }}
    where type in ('CREATE', 'CREATE2')
        and to_address is not null
        {% if is_incremental() %}
            and block_date >= dateadd(day, -3, current_date())
        {% endif %}
),

-- ... rest of logic same as Step 1.1 but without chain filter
```

**Benefits:**
- ✅ Single source of truth for all EVM contracts
- ✅ Automatically includes new chains when added to fact_evm_traces
- ✅ No per-chain duplication

#### Step 3.2: Create Multi-Chain Stablecoin Dimension

**File:** `models/dimensions/tokens/dim_stablecoin_contracts.sql`

**Purpose:** Replace per-chain stablecoin tables with unified dimension

**Code Pattern:**
```sql
{{ config(
    alias="dim_stablecoin_contracts",
    materialized="table",
    database="GOLD",
    schema="DIMENSIONS"
) }}

-- Unified stablecoin contracts across all chains
-- Joins chain metadata from dim_chains

with stablecoin_data as (
    select symbol, contract_address, num_decimals, coingecko_id, chains
    from (values
        ('USDC', '0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48', 6, 'usd-coin', ['ethereum', 'polygon', 'arbitrum', 'optimism', 'base']),
        ('USDT', '0xdAC17F958D2ee523a2206206994597C13D831ec7', 6, 'tether', ['ethereum', 'polygon', 'arbitrum', 'optimism']),
        ('DAI', '0x6B175474E89094C44Da98b954EedeAC495271d0F', 18, 'dai', ['ethereum', 'polygon', 'arbitrum', 'optimism'])
    ) as t(symbol, contract_address, num_decimals, coingecko_id, chains)
),

-- Explode arrays and join to dim_chains
stablecoin_per_chain as (
    select
        s.symbol,
        lower(s.contract_address) as contract_address,
        s.num_decimals,
        s.coingecko_id,
        c.artemis_chain_id,
        c.chain,
        c.vm_type
    from stablecoin_data s,
    lateral flatten(input => s.chains) f
    inner join {{ ref("gold_chains_metadata") }} c
        on f.value = c.chain
        and c.is_current = true
)

select * from stablecoin_per_chain
```

**Benefits:**
- ✅ Single VALUES statement for cross-chain tokens
- ✅ Automatic expansion to multiple chains
- ✅ Includes `artemis_chain_id` for proper joins
- ✅ No duplication of USDC/USDT across chain-specific tables

---

### Phase 4: Advanced Features (Optional)

#### Feature 1: Contract Labeling System

**Goal:** Build comprehensive address labeling (DEX, bridges, protocols, etc.)

**Approach:**
1. Create `dim_contract_labels` seed/table with known contracts
2. Join contracts to labels in OUTPUT layer
3. Power wallet analytics and protocol classification

#### Feature 2: Builder Tags for All EVM Chains

**Goal:** Extend MEV builder tracking to L2s

**Approach:**
1. Research MEV builders on Base, Arbitrum, Optimism
2. Expand `dim_evm_builder_tags` with multi-chain data
3. Create OUTPUT layer enriched blocks for each chain

#### Feature 3: Contract Analytics Dashboard

**Goal:** Power contract deployment analytics

**Tables:**
- Daily/weekly/monthly contract deployment metrics
- Top deployers by chain
- Contract type classification (DEX, lending, NFT, etc.)

---

## Migration Path from Legacy

### Step-by-Step Migration

1. **Enable NextGen ancillary models** (Phase 1)
2. **Create OUTPUT layer enriched tables** (Phase 2)
3. **Test data quality** (compare with legacy)
4. **Update downstream consumers** (switch from legacy to NextGen)
5. **Deprecate legacy models** (after validation period)

### Data Quality Validation

**Contract Addresses:**
```sql
-- Compare counts
select 'legacy' as source, count(*) as contract_count
from PC_DBT_DB.PROD.dim_ethereum_contracts_legacy
union all
select 'nextgen', count(*)
from GOLD.ETHEREUM.dim_ethereum_contract_addresses

-- Spot check addresses
select l.contract_address, l.block_timestamp as legacy_ts, n.block_timestamp as nextgen_ts
from legacy l
full outer join GOLD.ETHEREUM.dim_ethereum_contract_addresses n
    on l.contract_address = n.contract_address
where l.contract_address is null or n.contract_address is null
limit 100
```

**Builder-Enriched Blocks:**
```sql
-- Compare builder distributions
select 'legacy' as source, builder_name, count(*) as block_count
from legacy.fact_ethereum_blocks
group by builder_name
union all
select 'nextgen', builder_name, count(*)
from OUTPUT.ETHEREUM.fact_ethereum_blocks_enriched
group by builder_name
order by source, block_count desc
```

---

## Implementation Checklist

### Phase 1: Contract Discovery
- [ ] Update `dim_ethereum_contract_addresses.sql` (set enabled=true, update logic)
- [ ] Update `dim_ethereum_builder_tags.sql` (set enabled=true, add artemis_chain_id)
- [ ] Test models in dev environment
- [ ] Run full refresh on both models
- [ ] Validate contract counts vs legacy
- [ ] Document any discrepancies

### Phase 2: OUTPUT Layer
- [ ] Create `models/outputs/chain_derived/evm/ethereum/` folder
- [ ] Create `fact_ethereum_blocks_enriched.sql`
- [ ] Create `fact_ethereum_contract_deployments.sql`
- [ ] Test incremental strategy
- [ ] Compare outputs to legacy
- [ ] Update schema.yml with tests

### Phase 3: Multi-Chain (Future)
- [ ] Create `dim_evm_contract_addresses.sql` (all chains)
- [ ] Create `dim_stablecoin_contracts.sql` (unified)
- [ ] Expand builder tags to Base, Arbitrum
- [ ] Create OUTPUT enriched blocks for each chain

### Phase 4: Migration (Future)
- [ ] Identify all legacy consumers
- [ ] Update consuming models to use NextGen
- [ ] Run parallel testing period (both legacy and NextGen)
- [ ] Deprecate legacy models
- [ ] Remove legacy code

---

## Related Documentation

- `LEGACY_ANCILLARY_FLOW.md` - Overview of legacy contract discovery
- `DESIGN_DECISIONS.md` - Architecture decisions
- `SCHEMA_REFERENCE.md` - Core layer schema definitions
- `ARCHITECTURE.md` - Overall system architecture
- `chains/evm/ethereum/README.md` - Ethereum pipeline overview

---

## Success Criteria

**Phase 1 Complete When:**
- [ ] dim_ethereum_contract_addresses enabled and tested
- [ ] dim_ethereum_builder_tags enabled and tested
- [ ] Contract counts match legacy (within 1%)
- [ ] Builder tags match legacy (100%)

**Phase 2 Complete When:**
- [ ] OUTPUT layer structure created
- [ ] fact_ethereum_blocks_enriched produces correct results
- [ ] fact_ethereum_contract_deployments matches legacy metrics
- [ ] All tests passing

**Phase 3 Complete When:**
- [ ] Multi-chain contract discovery working
- [ ] Stablecoin dimension unified
- [ ] Builder tags expanded to L2s

**Full Migration Complete When:**
- [ ] All downstream consumers using NextGen
- [ ] Legacy models deprecated
- [ ] Documentation updated
- [ ] No cross-project dependencies remain
