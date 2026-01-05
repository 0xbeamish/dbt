# Legacy Ancillary Usage Mapping

## Overview

This document maps where the NextGen ancillary files (`dim_ethereum_contract_addresses` and `dim_ethereum_builder_tags`) are utilized in the **legacy ethereum flows** located in `models/staging/ethereum/` and `macros/`.

---

## 1. Builder Tags Usage

### Legacy Table: `dim_builder_contracts_tagged`

**Location:** `models/dimensions/contracts/dim_builder_contracts_tagged.sql`

**NextGen Equivalent:** `nextgen_dbt/models/chains/evm/ethereum/seeds/ethereum_builder_tags.csv` (seed file, enriched in Bronze layer)

### Usage in Legacy Flows

#### 1.1 `fact_ethereum_blocks.sql` (PRIMARY USAGE)

**Location:** `models/staging/ethereum/fact_ethereum_blocks.sql`

**Lines:** 36-37

**Code:**
```sql
from {{ source('ETHEREUM_FLIPSIDE', 'fact_blocks') }} t1
left join
    {{ ref("dim_builder_contracts_tagged") }} t2
    on lower(t1.miner) = lower(t2.address)
```

**Purpose:**
- Enriches blocks with MEV builder metadata
- Adds 4 columns: `builder_name`, `censors`, `entity`, `category`
- Uses LEFT JOIN to preserve all blocks (unknown builders get defaults)

**Enrichment Logic:**
```sql
case when t2.name is null then 'Unknown' else t2.name end as builder_name,
case when t2.censors is null then 'Non-Censoring' else t2.censors end as censors,
case when t2.entity is null then 'Unknown' else t2.entity end as entity,
case when t2.category is null then 'Block Proposer' else t2.category end as category,
```

**Output Columns Added:**
- `builder_name` VARCHAR - MEV builder name (default: 'Unknown')
- `censors` VARCHAR - Censorship status (default: 'Non-Censoring')
- `entity` VARCHAR - Builder entity (default: 'Unknown')
- `category` VARCHAR - Builder category (default: 'Block Proposer')

**Key Pattern:**
- **Address normalization:** Uses `lower()` on both sides of join
- **LEFT JOIN:** Preserves all blocks even if builder unknown
- **COALESCE/CASE:** Provides defaults for unknown builders

#### 1.2 `fact_ethereum_block_producers_silver.sql` (DOWNSTREAM USAGE)

**Location:** `models/staging/ethereum/fact_ethereum_block_producers_silver.sql`

**Lines:** 11-12

**Code:**
```sql
from {{ ref("fact_ethereum_blocks") }}
```

**Purpose:**
- Aggregates block production metrics by builder
- Uses builder tags from `fact_ethereum_blocks` (which already has builder enrichment)
- Groups by `builder_name`, `censors` to track MEV builder activity

**Output:**
- Daily block production counts per builder
- Censoring vs. non-censoring builder metrics
- Used for MEV analytics dashboards

**Dependency Chain:**
```
dim_builder_contracts_tagged
  ↓ (LEFT JOIN)
fact_ethereum_blocks
  ↓ (aggregation)
fact_ethereum_block_producers_silver
```

---

## 2. Contract Discovery Usage

### Legacy Macro: `get_contract_deployments`

**Location:** `macros/contracts/get_contract_deployments.sql`

**NextGen Equivalent:** `nextgen_dbt/models/chains/evm/ethereum/ancillary/dim_ethereum_contract_addresses.sql` (simple model querying `fact_evm_traces`, no macro needed)

### Usage in Legacy Flows

#### 2.1 `fact_ethereum_contracts.sql` (PRIMARY USAGE)

**Location:** `models/staging/ethereum/fact_ethereum_contracts.sql`

**Code:**
```sql
{{ config(materialized="incremental", unique_key="date", snowflake_warehouse='ETHEREUM') }}

{{get_contract_deployments("ethereum")}}
```

**Purpose:**
- Weekly contract deployment metrics
- Aggregates contract deployments by week
- Counts unique deployers and total contracts deployed

**Macro Implementation:**
```sql
{% macro get_contract_deployments(chain) %}
select
    '{{chain}}' as chain,
    date_trunc(week, block_timestamp) as date,
    count(distinct from_address) as contract_deployers,
    count(*) as contracts_deployed
from {{ source('ETHEREUM_FLIPSIDE', 'fact_traces') }}
where type in ('CREATE', 'CREATE2')
and trace_succeeded
{% if is_incremental() %}
    and block_timestamp >= (select max(date) from {{ this }})
{% endif %}
group by date
order by date desc
{% endmacro %}
```

**Output Schema:**
| Column | Type | Description |
|--------|------|-------------|
| `chain` | VARCHAR | Always 'ethereum' |
| `date` | DATE | Week start date (Monday) |
| `contract_deployers` | INTEGER | Unique deployer addresses per week |
| `contracts_deployed` | INTEGER | Total contracts deployed per week |

**Key Features:**
- **Weekly aggregation:** `date_trunc(week, block_timestamp)`
- **Successful traces only:** `trace_succeeded = true`
- **Incremental:** Only processes new weeks
- **Multi-chain support:** Macro accepts chain parameter

**Usage Pattern:**
- Powers contract deployment analytics
- Tracks ecosystem growth metrics
- Used in dashboards showing weekly contract deployment trends

---

## 3. Related Legacy Macros

### 3.1 `distinct_contract_addresses` Macro

**Location:** `macros/contracts/distinct_contract_addresses.sql`

**Purpose:** Extract unique contract addresses from CREATE/CREATE2 traces

**Used By:**
- Not directly used in `models/staging/ethereum/` (used in other chains)
- **NextGen uses this:** `dim_ethereum_contract_addresses.sql` calls this macro

**Legacy Pattern:**
```sql
{% macro distinct_contract_addresses(chain) %}
select
    min(block_timestamp) as block_timestamp,
    to_address as contract_address,
    min(type) as type
from ETHEREUM_FLIPSIDE.fact_traces
where type in ('CREATE', 'CREATE2')
    and contract_address is not null
    {% if is_incremental() %}
        and block_timestamp >= (select dateadd('day', -3, max(block_timestamp)) from {{ this }})
    {% endif %}
group by contract_address
{% endmacro %}
```

**NextGen Approach:**
- **No macro needed** - Contract discovery will be a simple SQL model querying `fact_evm_traces` directly
- **Location:** `nextgen_dbt/models/chains/evm/ethereum/ancillary/dim_ethereum_contract_addresses.sql`
- **Source:** `fact_evm_traces` (unified layer, not Flipside directly)
- **Pattern:** Simple SELECT with WHERE clause filtering for CREATE/CREATE2 traces

---

## 4. Migration Mapping

### Legacy → NextGen Mapping

| Legacy Component | NextGen Equivalent | Status |
|-----------------|-------------------|--------|
| `dim_builder_contracts_tagged` | `ethereum_builder_tags` seed + Bronze enrichment | ✅ **Implemented** (enriched in Bronze, flows through all layers) |
| `get_contract_deployments("ethereum")` | `dim_ethereum_contract_addresses` (simple model) | 🔴 Disabled (`enabled=false`) - Will query `fact_evm_traces` directly |
| `fact_ethereum_blocks` (with builder join) | Builder enrichment in Bronze layer | ✅ **Implemented** (flows through Bronze → Silver → Gold → Unified) |
| `fact_ethereum_contracts` | `fact_ethereum_contract_deployments` (planned) | ⚠️ Not yet created - Will aggregate `dim_ethereum_contract_addresses` |

### Key Differences

#### Builder Tags

**Legacy:**
- Location: `models/dimensions/contracts/dim_builder_contracts_tagged.sql`
- Schema: `name, address, censors, entity, category, chain`
- Join: `lower(t1.miner) = lower(t2.address)` (address normalization in join)

**NextGen:**
- Location: `nextgen_dbt/models/chains/evm/ethereum/seeds/ethereum_builder_tags.csv` (seed file)
- Enrichment: Added in Bronze layer (`bronze_ethereum_blocks.sql`)
- Schema: `builder_name`, `builder_censors`, `builder_entity`, `builder_category` (explicit naming)
- Join: Addresses normalized in Bronze (no `lower()` needed in joins)
- Flow: Bronze → Silver → Gold → Unified → Core (available in all downstream models)
- Status: ✅ **Implemented** - Builder enrichment flows through entire pipeline

#### Contract Discovery

**Legacy:**
- Macro: `get_contract_deployments("ethereum")` - Weekly aggregation
- Source: `ETHEREUM_FLIPSIDE.fact_traces` (direct Flipside source)
- Output: Weekly metrics (date, deployers, contracts_deployed)

**NextGen:**
- Model: `dim_ethereum_contract_addresses` - Individual contract records
- Source: `fact_evm_traces` (unified layer) - **Simple SQL query, no macro needed**
- Pattern: Direct SELECT from `fact_evm_traces` with `WHERE type IN ('CREATE', 'CREATE2')`
- Output: Per-contract records (contract_address, deployment_date, artemis_chain_id, etc.)
- Status: 🔴 **Disabled** - Will be enabled as simple model (replaces legacy macro approach)

---

## 5. Usage Patterns Summary

### Pattern 1: Static VALUES Dimension (Builder Tags)

**Legacy:**
```sql
-- dim_builder_contracts_tagged.sql
select name, address, censors, entity, category, 'ethereum' as chain
from (values
    ('rsync-builder', '0x1f9090...', 'Censoring', 'rsync-builder', 'MEV Builder'),
    ...
) as t(name, address, censors, entity, category)
```

**Usage:**
```sql
-- fact_ethereum_blocks.sql
left join {{ ref("dim_builder_contracts_tagged") }} t2
    on lower(t1.miner) = lower(t2.address)
```

**NextGen Pattern:**
```sql
-- ethereum_builder_tags.csv (seed file)
address,builder_name,builder_censors,builder_entity,builder_category
0x1f9090...,rsync-builder,Censoring,rsync-builder,MEV Builder
...

-- bronze_ethereum_blocks.sql (enrichment in Bronze)
builder_tags as (
    select lower(address) as address, builder_name, builder_censors, builder_entity, builder_category
    from {{ ref("ethereum_builder_tags") }}
)
-- LEFT JOIN in Bronze, flows through all layers automatically
```

### Pattern 2: Macro-Based Discovery (Contract Deployments)

**Legacy:**
```sql
-- fact_ethereum_contracts.sql
{{get_contract_deployments("ethereum")}}
```

**Macro:**
```sql
-- get_contract_deployments.sql
select date_trunc(week, block_timestamp) as date,
       count(distinct from_address) as contract_deployers,
       count(*) as contracts_deployed
from ETHEREUM_FLIPSIDE.fact_traces
where type in ('CREATE', 'CREATE2')
group by date
```

**NextGen Pattern:**
```sql
-- dim_ethereum_contract_addresses.sql (simple model, no macro)
select
    min(block_timestamp) as block_timestamp,
    to_address as contract_address,
    artemis_chain_id,
    min(type) as deployment_type
from {{ ref("fact_evm_traces") }}
where type in ('CREATE', 'CREATE2')
    and to_address is not null
    and artemis_chain_id = (select artemis_chain_id from {{ ref("gold_chains_metadata") }} where chain = 'ethereum' and is_current = true)
{% if is_incremental() %}
    and block_date >= dateadd(day, -3, current_date())
{% endif %}
group by contract_address, artemis_chain_id
-- No macro needed - simple SQL query against unified traces
```

---

## 6. Files Referenced

### Legacy Files Using Ancillary Tables

1. **`models/staging/ethereum/fact_ethereum_blocks.sql`**
   - Uses: `dim_builder_contracts_tagged`
   - Join: Lines 36-37
   - Purpose: Block enrichment with builder metadata

2. **`models/staging/ethereum/fact_ethereum_block_producers_silver.sql`**
   - Uses: `fact_ethereum_blocks` (which has builder tags)
   - Purpose: Aggregates builder metrics

3. **`models/staging/ethereum/fact_ethereum_contracts.sql`**
   - Uses: `get_contract_deployments` macro
   - Purpose: Weekly contract deployment metrics

### Legacy Dimension/Macro Files

1. **`models/dimensions/contracts/dim_builder_contracts_tagged.sql`**
   - Static VALUES table
   - 5 MEV builder entries

2. **`macros/contracts/get_contract_deployments.sql`**
   - Weekly aggregation macro
   - Multi-chain support (ethereum, arbitrum, base, optimism, sei)

3. **`macros/contracts/distinct_contract_addresses.sql`**
   - Contract discovery macro (legacy approach)
   - **NextGen:** Replaced with simple SQL model querying `fact_evm_traces` directly (no macro needed)

---

## 7. Next Steps for Migration

### Builder Tags in NextGen: ✅ **IMPLEMENTED**

1. **Seed file:** `ethereum_builder_tags.csv` (maintainable CSV)
2. **Enrichment:** Added in Bronze layer (`bronze_ethereum_blocks.sql`)
3. **Flow:** Automatically flows through Bronze → Silver → Gold → Unified → Core
4. **Future:** Can migrate to `dim_contracts` with `is_builder_contract=true` filter (no downstream changes needed)

### To Enable Contract Discovery in NextGen:

1. **Update `dim_ethereum_contract_addresses.sql`:**
   - Set `enabled=true`
   - **Replace macro call with simple SQL query** against `fact_evm_traces`
   - Query pattern: `SELECT ... FROM fact_evm_traces WHERE type IN ('CREATE', 'CREATE2')`
   - Add `artemis_chain_id` support (filter to Ethereum chain)
   - Add proper clustering and incremental strategy
   - **No macro needed** - simple model is cleaner and more maintainable

2. **Create `fact_ethereum_contract_deployments.sql` in OUTPUT layer:**
   - Aggregate `dim_ethereum_contract_addresses` by week
   - Match legacy `fact_ethereum_contracts` output schema
   - Use incremental strategy

---

## 8. Key Takeaways

1. **Builder Tags:**
   - Used in **1 primary model** (`fact_ethereum_blocks`)
   - Enables **1 downstream aggregation** (`fact_ethereum_block_producers_silver`)
   - Simple LEFT JOIN pattern with address normalization

2. **Contract Discovery:**
   - Used via **macro** in `fact_ethereum_contracts`
   - Weekly aggregation pattern (not per-contract)
   - Powers ecosystem growth metrics

3. **Migration Path:**
   - ✅ Builder tags: **Implemented** (seed file + Bronze enrichment)
   - 🔴 Contract discovery: **Pending** (will be simple model, no macro)
   - ⚠️ OUTPUT layer models: Need to be created for contract deployment metrics

4. **Pattern Consistency:**
   - Legacy uses `lower()` for address normalization in joins
   - NextGen: Addresses pre-normalized in Bronze (no `lower()` needed in joins)
   - Both use LEFT JOIN to preserve all base rows
   - NextGen: Builder enrichment flows through all layers automatically (Bronze → Unified)

