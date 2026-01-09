# protocol_contracts Implementation Plan

**Date:** 2026-01-05
**Status:** Ready to Build
**Prerequisite:** `protocols` dimension must exist
**Objective:** Build complete RAW → BRONZE → SILVER → GOLD pipeline for protocol contract registry

---

## Overview

**Purpose:** Track protocol contract deployments across chains (tokens, routers, pools, vaults, etc.)

**Key Features:**
- Chain-specific contract tracking via FK to chains
- Protocol association via FK to protocols
- Natural keys in seed (protocol, chain, vm_type)
- Surrogate keys generated via JOIN in BRONZE
- SCD Type 2 for historical contract metadata changes

**Initial Data:** 222 stablecoin contracts from 19 chains

---

## Directory Structure

```
models/dimensions/protocol_contracts/
├── README.md
├── seeds/
│   ├── protocol_contracts_seed.csv       # ✅ Already created (222 contracts)
│   └── schema.yml
├── raw/
│   ├── raw_protocol_contracts_seed.sql
│   └── schema.yml
├── bronze/
│   ├── bronze_protocol_contracts_seed.sql
│   └── schema.yml
├── silver/
│   ├── silver_protocol_contracts_seed.sql
│   └── schema.yml
└── gold/
    ├── gold_protocol_contracts.sql       # Final table: protocol_contracts
    └── schema.yml
```

---

## Seed Schema

**File:** `seeds/protocol_contracts_seed.csv`

**Status:** ✅ Already created (222 rows)

**Columns:**
```csv
protocol,chain,vm_type,contract_address,contract_type,contract_subtype,token_symbol,token_name,decimals,deployment_block,deployment_date,deployment_tx_hash,deployer_address,description,is_proxy,implementation_address,is_active,deprecated_date,replacement_contract_id,source_system,source_identifier,first_observed_run_id
```

**Natural Keys:**
- `protocol` - Business key slug (e.g., "circle", "tether")
- `chain` - Chain name (e.g., "ethereum", "polygon")
- `vm_type` - VM type (e.g., "evm", "move", "svm")

**Composite Business Key:** `protocol` + `chain` + `contract_address`

---

## RAW Layer

**File:** `models/dimensions/protocol_contracts/raw/raw_protocol_contracts_seed.sql`

**Purpose:** Load seed CSV with minimal transformation (type casting only)

**Config:**
```sql
{{ config(
    alias="protocol_contracts_seed",
    materialized="view",
    database="RAW",
    schema="PROTOCOL_CONTRACTS"
) }}
```

**SQL:**
```sql
{{ config(
    alias="protocol_contracts_seed",
    materialized="view",
    database="RAW",
    schema="PROTOCOL_CONTRACTS"
) }}

select
    -- Natural keys
    PROTOCOL::varchar(16777216) as protocol,
    CHAIN::varchar(16777216) as chain,
    VM_TYPE::varchar(16777216) as vm_type,

    -- Contract identification
    CONTRACT_ADDRESS::varchar(16777216) as contract_address,
    CONTRACT_TYPE::varchar(16777216) as contract_type,
    CONTRACT_SUBTYPE::varchar(16777216) as contract_subtype,

    -- Token-specific fields
    TOKEN_SYMBOL::varchar(16777216) as token_symbol,
    TOKEN_NAME::varchar(16777216) as token_name,
    DECIMALS::number(38,0) as decimals,

    -- Deployment info
    DEPLOYMENT_BLOCK::number(38,0) as deployment_block,
    DEPLOYMENT_DATE::date as deployment_date,
    DEPLOYMENT_TX_HASH::varchar(16777216) as deployment_tx_hash,
    DEPLOYER_ADDRESS::varchar(16777216) as deployer_address,

    -- Metadata
    DESCRIPTION::varchar(16777216) as description,
    IS_PROXY::boolean as is_proxy,
    IMPLEMENTATION_ADDRESS::varchar(16777216) as implementation_address,

    -- Status
    IS_ACTIVE::boolean as is_active,
    DEPRECATED_DATE::date as deprecated_date,
    REPLACEMENT_CONTRACT_ID::varchar(16777216) as replacement_contract_id,

    -- Audit
    SOURCE_SYSTEM::varchar(16777216) as source_system,
    SOURCE_IDENTIFIER::varchar(16777216) as source_identifier,
    FIRST_OBSERVED_RUN_ID::varchar(16777216) as first_observed_run_id

from {{ source("nextgen_dbt", "protocol_contracts_seed") }}
```

**Schema.yml:**
```yaml
version: 2

models:
  - name: raw_protocol_contracts_seed
    description: Raw layer for protocol contracts from seed CSV
    config:
      alias: protocol_contracts_seed
      database: RAW
      schema: PROTOCOL_CONTRACTS
    columns:
      - name: protocol
        description: Protocol natural key (business slug)
        tests:
          - not_null
      - name: chain
        description: Chain natural key
        tests:
          - not_null
      - name: vm_type
        description: Virtual machine type
        tests:
          - not_null
      - name: contract_address
        description: Contract address (will be lowercased in BRONZE)
        tests:
          - not_null
      - name: contract_type
        description: Contract type classification
        tests:
          - not_null
          - accepted_values:
              values: ['token', 'router', 'pool', 'factory', 'vault', 'lending_pool', 'staking', 'nft', 'governance', 'bridge']
```

---

## BRONZE Layer

**File:** `models/dimensions/protocol_contracts/bronze/bronze_protocol_contracts_seed.sql`

**Purpose:**
- JOIN to chains for authoritative `artemis_chain_id`
- Generate `contract_id` composite key
- Normalize addresses (lowercase)
- Add observed_at timestamp

**Config:**
```sql
{{ config(
    alias="protocol_contracts_seed",
    materialized="incremental",
    unique_key=["contract_id", "observed_at"],
    incremental_strategy="merge",
    database="BRONZE",
    schema="PROTOCOL_CONTRACTS"
) }}
```

**SQL:**
```sql
{{ config(
    alias="protocol_contracts_seed",
    materialized="incremental",
    unique_key=["contract_id", "observed_at"],
    incremental_strategy="merge",
    database="BRONZE",
    schema="PROTOCOL_CONTRACTS"
) }}

with raw_source as (
    select *
    from {{ ref("raw_protocol_contracts_seed") }}
),
chains_lookup as (
    select
        chain,
        vm_type,
        artemis_chain_id
    from {{ ref("gold_chains_metadata") }}
    where is_current = true
)

select
    -- Natural keys
    pc.protocol,
    pc.chain,
    pc.vm_type,

    -- Foreign keys (generated via JOIN)
    cl.artemis_chain_id,

    -- Rename protocol → protocol_id for consistency with dimension naming
    pc.protocol as protocol_id,

    -- Generate contract_id composite key
    concat(cl.artemis_chain_id, ':', lower(pc.contract_address)) as contract_id,

    -- Contract identification (normalize addresses)
    lower(pc.contract_address) as contract_address,
    pc.contract_type,
    pc.contract_subtype,

    -- Token-specific fields
    pc.token_symbol,
    pc.token_name,
    pc.decimals,

    -- Deployment info
    pc.deployment_block,
    pc.deployment_date,
    pc.deployment_tx_hash,
    lower(pc.deployer_address) as deployer_address,

    -- Metadata
    pc.description,
    pc.is_proxy,
    lower(pc.implementation_address) as implementation_address,

    -- Status
    pc.is_active,
    pc.deprecated_date,
    pc.replacement_contract_id,

    -- Audit
    pc.source_system,
    pc.source_identifier,
    pc.first_observed_run_id,
    current_timestamp::timestamp_ntz as observed_at

from raw_source pc
inner join chains_lookup cl
    on pc.chain = cl.chain
    and pc.vm_type = cl.vm_type

{% if is_incremental() %}
    -- Only process new/changed rows
    where not exists (
        select 1
        from {{ this }} existing
        where existing.contract_id = concat(cl.artemis_chain_id, ':', lower(pc.contract_address))
          and existing.observed_at = current_timestamp::timestamp_ntz
    )
{% endif %}
```

**Key Features:**
- ✅ **JOIN to chains** for authoritative `artemis_chain_id`
- ✅ **Validates chain exists** (INNER JOIN will fail if chain not found)
- ✅ **Generates contract_id** using actual artemis_chain_id from chains
- ✅ **Normalizes addresses** (lowercase for consistency)
- ✅ **Incremental processing** to avoid duplicates

**Schema.yml:**
```yaml
version: 2

models:
  - name: bronze_protocol_contracts_seed
    description: Bronze layer with chains JOIN and contract_id generation
    config:
      alias: protocol_contracts_seed
      database: BRONZE
      schema: PROTOCOL_CONTRACTS
    columns:
      - name: contract_id
        description: Composite PK (artemis_chain_id:contract_address)
        tests:
          - not_null
      - name: protocol_id
        description: FK to protocols
        tests:
          - not_null
      - name: artemis_chain_id
        description: FK to chains (generated via JOIN)
        tests:
          - not_null
      - name: contract_address
        description: Lowercase contract address
        tests:
          - not_null
```

---

## SILVER Layer

**File:** `models/dimensions/protocol_contracts/silver/silver_protocol_contracts_seed.sql`

**Purpose:** SCD Type 2 implementation with change detection

**Config:**
```sql
{{ config(
    alias="protocol_contracts_seed",
    materialized="incremental",
    unique_key="change_id",
    incremental_strategy="merge",
    database="SILVER",
    schema="PROTOCOL_CONTRACTS"
) }}
```

**SQL:**
```sql
{{ config(
    alias="protocol_contracts_seed",
    materialized="incremental",
    unique_key="change_id",
    incremental_strategy="merge",
    database="SILVER",
    schema="PROTOCOL_CONTRACTS"
) }}

with bronze_source as (
    select *
    from {{ ref("bronze_protocol_contracts_seed") }}
    {% if is_incremental() %}
        where observed_at > (select max(ingested_at) from {{ this }})
    {% endif %}
),
existing_rows as (
    {% if is_incremental() %}
        select
            contract_id,
            protocol_id,
            artemis_chain_id,
            chain,
            vm_type,
            contract_address,
            contract_type,
            contract_subtype,
            token_symbol,
            token_name,
            decimals,
            deployment_block,
            deployment_date,
            deployment_tx_hash,
            deployer_address,
            description,
            is_proxy,
            implementation_address,
            is_active,
            deprecated_date,
            replacement_contract_id,
            source_system,
            source_identifier,
            first_observed_run_id,
            effective_start_ts as change_ts,
            ingested_at as observed_at,
            change_id,
            attribute_hash
        from {{ this }}
    {% else %}
        select
            null::varchar as contract_id,
            null::varchar as protocol_id,
            null::varchar as artemis_chain_id,
            null::varchar as chain,
            null::varchar as vm_type,
            null::varchar as contract_address,
            null::varchar as contract_type,
            null::varchar as contract_subtype,
            null::varchar as token_symbol,
            null::varchar as token_name,
            null::number as decimals,
            null::number as deployment_block,
            null::date as deployment_date,
            null::varchar as deployment_tx_hash,
            null::varchar as deployer_address,
            null::varchar as description,
            null::boolean as is_proxy,
            null::varchar as implementation_address,
            null::boolean as is_active,
            null::date as deprecated_date,
            null::varchar as replacement_contract_id,
            null::varchar as source_system,
            null::varchar as source_identifier,
            null::varchar as first_observed_run_id,
            null::timestamp_ntz as change_ts,
            null::timestamp_ntz as observed_at,
            null::varchar as change_id,
            null::varchar as attribute_hash
        where false
    {% endif %}
),
new_rows_with_hash as (
    select
        contract_id,
        protocol_id,
        artemis_chain_id,
        chain,
        vm_type,
        contract_address,
        contract_type,
        contract_subtype,
        token_symbol,
        token_name,
        decimals,
        deployment_block,
        deployment_date,
        deployment_tx_hash,
        deployer_address,
        description,
        is_proxy,
        implementation_address,
        is_active,
        deprecated_date,
        replacement_contract_id,
        source_system,
        source_identifier,
        first_observed_run_id,
        observed_at as change_ts,
        observed_at,

        -- Attribute hash (mutable fields only)
        md5(
            concat_ws(
                '|',
                coalesce(protocol_id, ''),
                coalesce(contract_type, ''),
                coalesce(contract_subtype, ''),
                coalesce(token_symbol, ''),
                coalesce(token_name, ''),
                coalesce(cast(decimals as varchar), ''),
                coalesce(cast(deployment_block as varchar), ''),
                coalesce(to_char(deployment_date, 'YYYY-MM-DD'), ''),
                coalesce(deployment_tx_hash, ''),
                coalesce(deployer_address, ''),
                coalesce(description, ''),
                coalesce(cast(is_proxy as varchar), ''),
                coalesce(implementation_address, ''),
                coalesce(cast(is_active as varchar), ''),
                coalesce(to_char(deprecated_date, 'YYYY-MM-DD'), ''),
                coalesce(replacement_contract_id, ''),
                coalesce(source_system, '')
            )
        ) as attribute_hash,

        -- Change ID
        {{ dbt_utils.generate_surrogate_key([
            "contract_id",
            "change_ts",
            "source_system"
        ]) }} as change_id

    from bronze_source
),
all_rows as (
    select * from existing_rows
    union all
    select * from new_rows_with_hash
),
with_hash as (
    select
        *,
        -- Recompute attribute_hash for existing rows
        md5(
            concat_ws(
                '|',
                coalesce(protocol_id, ''),
                coalesce(contract_type, ''),
                coalesce(contract_subtype, ''),
                coalesce(token_symbol, ''),
                coalesce(token_name, ''),
                coalesce(cast(decimals as varchar), ''),
                coalesce(cast(deployment_block as varchar), ''),
                coalesce(to_char(deployment_date, 'YYYY-MM-DD'), ''),
                coalesce(deployment_tx_hash, ''),
                coalesce(deployer_address, ''),
                coalesce(description, ''),
                coalesce(cast(is_proxy as varchar), ''),
                coalesce(implementation_address, ''),
                coalesce(cast(is_active as varchar), ''),
                coalesce(to_char(deprecated_date, 'YYYY-MM-DD'), ''),
                coalesce(replacement_contract_id, ''),
                coalesce(source_system, '')
            )
        ) as recomputed_attribute_hash
    from all_rows
),
change_detection as (
    select
        *,
        lag(recomputed_attribute_hash) over (
            partition by contract_id
            order by change_ts
        ) as previous_hash
    from with_hash
),
actual_changes as (
    select *
    from change_detection
    where previous_hash is null or recomputed_attribute_hash <> previous_hash
),
scd_windowing as (
    select
        *,
        lead(change_ts) over (
            partition by contract_id
            order by change_ts
        ) as next_change_ts
    from actual_changes
)

select
    contract_id,
    protocol_id,
    artemis_chain_id,
    chain,
    vm_type,
    contract_address,
    contract_type,
    contract_subtype,
    token_symbol,
    token_name,
    decimals,
    deployment_block,
    deployment_date,
    deployment_tx_hash,
    deployer_address,
    description,
    is_proxy,
    implementation_address,
    is_active,
    deprecated_date,
    replacement_contract_id,
    source_system,
    source_identifier,
    first_observed_run_id,

    -- SCD Type 2 fields
    change_ts as effective_start_ts,
    coalesce(
        next_change_ts - interval '0.001 seconds',
        to_timestamp_ntz('9999-12-31')
    ) as effective_end_ts,
    next_change_ts is null as is_current,

    -- Audit
    observed_at as ingested_at,
    current_timestamp::timestamp_ntz as updated_at,
    recomputed_attribute_hash as attribute_hash,
    change_id

from scd_windowing
```

**Key Features:**
- ✅ **SCD Type 2** with effective_start_ts, effective_end_ts, is_current
- ✅ **Change detection** via attribute_hash comparison
- ✅ **Incremental processing** with existing row merging
- ✅ **Windowing functions** for temporal ranges

**Schema.yml:**
```yaml
version: 2

models:
  - name: silver_protocol_contracts_seed
    description: Silver layer with SCD Type 2 change tracking
    config:
      alias: protocol_contracts_seed
      database: SILVER
      schema: PROTOCOL_CONTRACTS
    tests:
      - dbt_utils.unique_combination_of_columns:
          combination_of_columns:
            - contract_id
            - effective_start_ts
    columns:
      - name: contract_id
        tests:
          - not_null
      - name: effective_start_ts
        tests:
          - not_null
      - name: is_current
        tests:
          - not_null
      - name: attribute_hash
        tests:
          - not_null
```

---

## GOLD Layer

**File:** `models/dimensions/protocol_contracts/gold/gold_protocol_contracts.sql`

**Purpose:** Final published dimension table

**Config:**
```sql
{{ config(
    alias="protocol_contracts",
    materialized="incremental",
    unique_key="change_id",
    incremental_strategy="merge",
    database="GOLD",
    schema="PROTOCOL_CONTRACTS"
) }}
```

**SQL:**
```sql
{{ config(
    alias="protocol_contracts",
    materialized="incremental",
    unique_key="change_id",
    incremental_strategy="merge",
    database="GOLD",
    schema="PROTOCOL_CONTRACTS"
) }}

with combined_sources as (
    select *
    from {{ ref("silver_protocol_contracts_seed") }}
    {% if is_incremental() %}
        where change_id not in (select change_id from {{ this }})
    {% endif %}

    -- Future: UNION ALL with manual sources
    -- union all
    -- select * from {{ ref("silver_protocol_contracts_manual") }}
),
deduplicated as (
    select *
    from combined_sources
    qualify row_number() over (
        partition by contract_id, effective_start_ts
        order by source_system  -- seed has higher priority than manual (if we add manual later)
    ) = 1
)

select
    change_id,
    contract_id,
    protocol_id,
    artemis_chain_id,
    chain,
    vm_type,
    contract_address,
    contract_type,
    contract_subtype,
    token_symbol,
    token_name,
    decimals,
    deployment_block,
    deployment_date,
    deployment_tx_hash,
    deployer_address,
    description,
    is_proxy,
    implementation_address,
    is_active,
    deprecated_date,
    replacement_contract_id,
    source_system,
    source_identifier,
    first_observed_run_id,
    effective_start_ts,
    effective_end_ts,
    is_current,
    ingested_at,
    updated_at,
    attribute_hash
from deduplicated
```

**Schema.yml:**
```yaml
version: 2

models:
  - name: gold_protocol_contracts
    description: |
      Protocol contract registry tracking contract deployments across chains.

      SCD Type 2 dimension with historical tracking of contract metadata changes.

      Primary use cases:
      - Stablecoin contract tracking
      - DEX router/pool identification
      - Protocol deployment mapping
    config:
      alias: protocol_contracts
      database: GOLD
      schema: PROTOCOL_CONTRACTS
    tests:
      - dbt_utils.unique_combination_of_columns:
          combination_of_columns:
            - contract_id
            - effective_start_ts
    columns:
      - name: change_id
        description: Unique identifier for each change (SCD Type 2 PK)
        tests:
          - not_null
          - unique
      - name: contract_id
        description: Composite business key (artemis_chain_id:contract_address)
        tests:
          - not_null
      - name: protocol_id
        description: FK to protocols.protocol_id
        tests:
          - not_null
          - relationships:
              to: ref('gold_protocols')
              field: protocol_id
      - name: artemis_chain_id
        description: FK to chains.artemis_chain_id
        tests:
          - not_null
          - relationships:
              to: ref('gold_chains_metadata')
              field: artemis_chain_id
      - name: chain
        description: Human-readable chain name
        tests:
          - not_null
      - name: contract_address
        description: Lowercase contract address
        tests:
          - not_null
      - name: contract_type
        description: Contract classification
        tests:
          - not_null
          - accepted_values:
              values: ['token', 'router', 'pool', 'factory', 'vault', 'lending_pool', 'staking', 'nft', 'governance', 'bridge']
      - name: is_current
        description: Whether this is the current version (SCD Type 2)
        tests:
          - not_null
```

---

## Build Order

### Step 1: Seed Registration
```bash
# Ensure seed is registered in dbt_project.yml
# seeds/
#   protocol_contracts_seed:
#     +enabled: true
```

### Step 2: Build RAW
```bash
dbt run --select raw_protocol_contracts_seed
```

**Expected:** View created in RAW.PROTOCOL_CONTRACTS

### Step 3: Build BRONZE (with chains JOIN)
```bash
dbt run --select bronze_protocol_contracts_seed
```

**Expected:** 222 rows in BRONZE.PROTOCOL_CONTRACTS
**Validation:** Check contract_id format and artemis_chain_id populated

### Step 4: Build SILVER (SCD Type 2)
```bash
dbt run --select silver_protocol_contracts_seed
```

**Expected:** 222 rows with is_current=true, effective_end_ts='9999-12-31'

### Step 5: Build GOLD
```bash
dbt run --select gold_protocol_contracts
```

**Expected:** Final table at GOLD.PROTOCOL_CONTRACTS.protocol_contracts

### Step 6: Run Tests
```bash
dbt test --select gold_protocol_contracts
```

**Expected:** All FK relationships, uniqueness, not_null tests pass

---

## Validation Queries

### Check Contract Count by Chain
```sql
SELECT
    c.chain,
    c.vm_type,
    COUNT(*) as contract_count,
    COUNT(DISTINCT pc.protocol_id) as unique_protocols
FROM GOLD.PROTOCOL_CONTRACTS.protocol_contracts pc
JOIN GOLD.CHAINS_METADATA.chains c
    ON pc.artemis_chain_id = c.artemis_chain_id
    AND c.is_current = true
WHERE pc.is_current = true
GROUP BY c.chain, c.vm_type
ORDER BY contract_count DESC;
```

### Check Protocol Contract Coverage
```sql
SELECT
    p.protocol_id,
    p.protocol_name,
    COUNT(DISTINCT pc.artemis_chain_id) as chains_deployed,
    COUNT(*) as total_contracts
FROM GOLD.PROTOCOLS.protocols p
LEFT JOIN GOLD.PROTOCOL_CONTRACTS.protocol_contracts pc
    ON p.protocol_id = pc.protocol_id
    AND pc.is_current = true
WHERE p.is_current = true
GROUP BY p.protocol_id, p.protocol_name
ORDER BY chains_deployed DESC, total_contracts DESC;
```

### Validate Natural Key → Surrogate Key Mapping
```sql
-- Verify contract_id matches the JOIN-generated artemis_chain_id
SELECT
    pc.contract_id,
    pc.artemis_chain_id,
    pc.chain,
    pc.vm_type,
    c.artemis_chain_id as chains_artemis_chain_id,
    pc.contract_id = CONCAT(c.artemis_chain_id, ':', pc.contract_address) as id_matches
FROM GOLD.PROTOCOL_CONTRACTS.protocol_contracts pc
JOIN GOLD.CHAINS_METADATA.chains c
    ON pc.chain = c.chain
    AND pc.vm_type = c.vm_type
    AND c.is_current = true
WHERE pc.is_current = true
LIMIT 10;
```

---

## Success Criteria

- ✅ All 222 contracts loaded
- ✅ FK to protocols valid (no orphans)
- ✅ FK to chains valid (no orphans)
- ✅ contract_id format correct (artemis_chain_id:address)
- ✅ All addresses lowercase
- ✅ SCD Type 2 working (is_current=true for all initial loads)
- ✅ All tests passing

---

## Future Enhancements

1. **Manual source**: Add `silver_protocol_contracts_manual` for curator-added contracts
2. **Automated discovery**: Detect new contract deployments via event logs
3. **Metadata enrichment**: Add token_name, deployer_address via on-chain lookups
4. **Contract verification**: Add verified_at, verification_source fields

---

**Status:** Ready to build after protocols dimension is complete
**Estimated Time:** 1-2 days
**Dependencies:** protocols, chains
