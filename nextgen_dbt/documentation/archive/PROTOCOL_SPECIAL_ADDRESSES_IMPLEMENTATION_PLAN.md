# protocol_special_addresses Implementation Plan

**Date:** 2026-01-05
**Status:** Ready to Build (Pending Data Extraction)
**Prerequisites:** `protocols` and `chains` dimensions must exist
**Objective:** Build complete RAW → BRONZE → SILVER → GOLD pipeline for protocol special addresses (treasury, bridges, fee collectors, etc.)

---

## Overview

**Purpose:** Track special addresses associated with protocols (treasuries, bridges, fee collectors, multisigs, reserves)

**Key Features:**
- Relationship-based tracking (treasury, bridge, fee_collector, etc.)
- Chain-specific via FK to chains
- Protocol association via FK to protocols
- Bridge-specific fields (destination_chain_id, bridge_direction)
- Natural keys in seed (protocol, chain, special_address)
- SCD Type 2 for historical relationship changes

**Initial Data:** Stablecoin premint and bridge addresses (to be extracted)

---

## Directory Structure

```
models/dimensions/protocol_special_addresses/
├── README.md
├── seeds/
│   ├── protocol_special_addresses_seed.csv   # To be created
│   └── schema.yml
├── raw/
│   ├── raw_protocol_special_addresses_seed.sql
│   └── schema.yml
├── bronze/
│   ├── bronze_protocol_special_addresses_seed.sql
│   └── schema.yml
├── silver/
│   ├── silver_protocol_special_addresses_seed.sql
│   └── schema.yml
└── gold/
    ├── gold_protocol_special_addresses.sql   # Final table
    └── schema.yml
```

---

## Seed Schema

**File:** `seeds/protocol_special_addresses_seed.csv`

**Status:** ⏳ To be created (Phase 2 Task 2.2: Extract from legacy)

**Columns:**
```csv
protocol,chain,vm_type,primary_contract_address,special_address,relationship_type,relationship_subtype,destination_chain,destination_vm_type,bridge_direction,description,address_label,is_active,deprecated_date,source_system,source_identifier
```

**Natural Keys:**
- `protocol` - Protocol slug (e.g., "circle", "tether")
- `chain` - Chain name (e.g., "ethereum", "polygon")
- `vm_type` - VM type (e.g., "evm", "move")
- `special_address` - The special address itself

**Composite Business Key:** `protocol` + `chain` + `special_address`

**Sample Data:**
```csv
protocol,chain,vm_type,primary_contract_address,special_address,relationship_type,relationship_subtype,destination_chain,destination_vm_type,bridge_direction,description,address_label,is_active,deprecated_date,source_system,source_identifier
circle,ethereum,evm,0xa0b86991c6218b36c1d19d4a2e9eb0ce3606eb48,0x5754284f345afc66a98fbb0a0afe71e0f007b949,treasury,primary_reserve,,,,"USDC treasury/reserve address on Ethereum",USDC Treasury,TRUE,,legacy_migration,usdc_treasury_ethereum
tether,ethereum,evm,0xdac17f958d2ee523a2206206994597c13d831ec7,0x5754284f345afc66a98fbb0a0afe71e0f007b949,treasury,primary_reserve,,,,"USDT treasury/reserve address on Ethereum",USDT Treasury,TRUE,,legacy_migration,usdt_treasury_ethereum
circle,ethereum,evm,0xa0b86991c6218b36c1d19d4a2e9eb0ce3606eb48,0x3ee18b2214aff97000d974cf647e7c347e8fa585,bridge,wormhole,polygon,evm,bidirectional,"Wormhole bridge for USDC Ethereum → Polygon",Wormhole USDC Bridge,TRUE,,legacy_migration,usdc_wormhole_eth_poly
```

---

## Data Extraction Script

**File:** `dbt_scripts/extract_stablecoin_special_addresses.py`

**Purpose:** Extract premint and bridge addresses from legacy VALUES statements

**Source Files:**
- `models/staging/*/fact_*_stablecoin_premint_addresses.sql`
- `models/staging/*/fact_*_stablecoin_bridge_addresses.sql`

**Script Structure:**
```python
#!/usr/bin/env python3
"""
Extract stablecoin special addresses from legacy VALUES statements.

Extracts:
- Premint addresses (treasury/reserve)
- Bridge addresses (cross-chain bridges)
"""

import glob
import re
import csv
from typing import List, Dict

def extract_premint_addresses() -> List[Dict]:
    """Extract premint/treasury addresses."""
    # Parse: ('contract_address', 'premint_address', 'type', 'description')
    pass

def extract_bridge_addresses() -> List[Dict]:
    """Extract bridge addresses."""
    # Parse: ('contract_address', 'bridge_address', 'bridge_type', 'dest_chain', 'description')
    pass

# Map to new schema with relationship_type/relationship_subtype
# Output: protocol_special_addresses_seed.csv
```

**Note:** Implementation deferred to Phase 2 Task 2.2

---

## RAW Layer

**File:** `models/dimensions/protocol_special_addresses/raw/raw_protocol_special_addresses_seed.sql`

**Purpose:** Load seed CSV with minimal transformation

**Config:**
```sql
{{ config(
    alias="protocol_special_addresses_seed",
    materialized="view",
    database="RAW",
    schema="PROTOCOL_SPECIAL_ADDRESSES"
) }}
```

**SQL:**
```sql
{{ config(
    alias="protocol_special_addresses_seed",
    materialized="view",
    database="RAW",
    schema="PROTOCOL_SPECIAL_ADDRESSES"
) }}

select
    -- Natural keys
    PROTOCOL::varchar(16777216) as protocol,
    CHAIN::varchar(16777216) as chain,
    VM_TYPE::varchar(16777216) as vm_type,

    -- Primary contract (optional FK to protocol_contracts)
    PRIMARY_CONTRACT_ADDRESS::varchar(16777216) as primary_contract_address,

    -- Special address identification
    SPECIAL_ADDRESS::varchar(16777216) as special_address,
    RELATIONSHIP_TYPE::varchar(16777216) as relationship_type,
    RELATIONSHIP_SUBTYPE::varchar(16777216) as relationship_subtype,

    -- Bridge-specific fields
    DESTINATION_CHAIN::varchar(16777216) as destination_chain,
    DESTINATION_VM_TYPE::varchar(16777216) as destination_vm_type,
    BRIDGE_DIRECTION::varchar(16777216) as bridge_direction,

    -- Metadata
    DESCRIPTION::varchar(16777216) as description,
    ADDRESS_LABEL::varchar(16777216) as address_label,

    -- Status
    IS_ACTIVE::boolean as is_active,
    DEPRECATED_DATE::date as deprecated_date,

    -- Audit
    SOURCE_SYSTEM::varchar(16777216) as source_system,
    SOURCE_IDENTIFIER::varchar(16777216) as source_identifier

from {{ source("nextgen_dbt", "protocol_special_addresses_seed") }}
```

**Schema.yml:**
```yaml
version: 2

models:
  - name: raw_protocol_special_addresses_seed
    description: Raw layer for protocol special addresses from seed CSV
    config:
      alias: protocol_special_addresses_seed
      database: RAW
      schema: PROTOCOL_SPECIAL_ADDRESSES
    columns:
      - name: protocol
        description: Protocol natural key
        tests:
          - not_null
      - name: chain
        description: Chain natural key
        tests:
          - not_null
      - name: special_address
        description: The special address (will be lowercased in BRONZE)
        tests:
          - not_null
      - name: relationship_type
        description: Type of relationship to protocol
        tests:
          - not_null
          - accepted_values:
              values: ['treasury', 'bridge', 'fee_collector', 'multisig', 'reserve', 'controller', 'pegkeeper', 'oft', 'deployer', 'admin', 'minter', 'burner']
```

---

## BRONZE Layer

**File:** `models/dimensions/protocol_special_addresses/bronze/bronze_protocol_special_addresses_seed.sql`

**Purpose:**
- JOIN to chains for authoritative `artemis_chain_id`
- JOIN to chains for `destination_chain_id` (for bridges)
- Generate `special_address_id` composite key
- Normalize addresses (lowercase)

**Config:**
```sql
{{ config(
    alias="protocol_special_addresses_seed",
    materialized="incremental",
    unique_key=["special_address_id", "observed_at"],
    incremental_strategy="merge",
    database="BRONZE",
    schema="PROTOCOL_SPECIAL_ADDRESSES"
) }}
```

**SQL:**
```sql
{{ config(
    alias="protocol_special_addresses_seed",
    materialized="incremental",
    unique_key=["special_address_id", "observed_at"],
    incremental_strategy="merge",
    database="BRONZE",
    schema="PROTOCOL_SPECIAL_ADDRESSES"
) }}

with raw_source as (
    select *
    from {{ ref("raw_protocol_special_addresses_seed") }}
),
chains_lookup as (
    select
        chain,
        vm_type,
        artemis_chain_id
    from {{ ref("gold_chains_metadata") }}
    where is_current = true
),
destination_chains_lookup as (
    select
        chain,
        vm_type,
        artemis_chain_id
    from {{ ref("gold_chains_metadata") }}
    where is_current = true
)

select
    -- Natural keys
    sa.protocol,
    sa.chain,
    sa.vm_type,

    -- Foreign keys (generated via JOIN)
    cl.artemis_chain_id,

    -- Rename protocol → protocol_id
    sa.protocol as protocol_id,

    -- Primary contract (optional)
    lower(sa.primary_contract_address) as primary_contract_address,

    -- Generate special_address_id composite key
    concat(
        cl.artemis_chain_id,
        ':',
        sa.protocol,
        ':',
        lower(sa.special_address)
    ) as special_address_id,

    -- Special address identification (normalized)
    lower(sa.special_address) as special_address,
    sa.relationship_type,
    sa.relationship_subtype,

    -- Bridge-specific fields
    sa.destination_chain,
    sa.destination_vm_type,
    dcl.artemis_chain_id as destination_chain_id,
    sa.bridge_direction,

    -- Metadata
    sa.description,
    sa.address_label,

    -- Status
    sa.is_active,
    sa.deprecated_date,

    -- Audit
    sa.source_system,
    sa.source_identifier,
    current_timestamp::timestamp_ntz as observed_at

from raw_source sa
inner join chains_lookup cl
    on sa.chain = cl.chain
    and sa.vm_type = cl.vm_type
left join destination_chains_lookup dcl
    on sa.destination_chain = dcl.chain
    and sa.destination_vm_type = dcl.vm_type

{% if is_incremental() %}
    where not exists (
        select 1
        from {{ this }} existing
        where existing.special_address_id = concat(
            cl.artemis_chain_id,
            ':',
            sa.protocol,
            ':',
            lower(sa.special_address)
        )
        and existing.observed_at = current_timestamp::timestamp_ntz
    )
{% endif %}
```

**Key Features:**
- ✅ **INNER JOIN to chains** for source chain artemis_chain_id
- ✅ **LEFT JOIN to chains** for destination chain (NULL for non-bridges)
- ✅ **Generates special_address_id** with protocol included in key
- ✅ **Normalizes addresses** (lowercase)
- ✅ **Validates relationships** via accepted_values in tests

**Schema.yml:**
```yaml
version: 2

models:
  - name: bronze_protocol_special_addresses_seed
    description: Bronze layer with chains JOINs and special_address_id generation
    config:
      alias: protocol_special_addresses_seed
      database: BRONZE
      schema: PROTOCOL_SPECIAL_ADDRESSES
    columns:
      - name: special_address_id
        description: Composite PK (artemis_chain_id:protocol:special_address)
        tests:
          - not_null
      - name: protocol_id
        description: FK to protocols
        tests:
          - not_null
      - name: artemis_chain_id
        description: FK to chains (source chain)
        tests:
          - not_null
      - name: destination_chain_id
        description: FK to chains (destination chain for bridges, NULL otherwise)
      - name: special_address
        description: Lowercase special address
        tests:
          - not_null
```

---

## SILVER Layer

**File:** `models/dimensions/protocol_special_addresses/silver/silver_protocol_special_addresses_seed.sql`

**Purpose:** SCD Type 2 implementation with change detection

**Config:**
```sql
{{ config(
    alias="protocol_special_addresses_seed",
    materialized="incremental",
    unique_key="change_id",
    incremental_strategy="merge",
    database="SILVER",
    schema="PROTOCOL_SPECIAL_ADDRESSES"
) }}
```

**SQL Structure:** (Similar to protocol_contracts SILVER layer)

**Key Components:**
1. `bronze_source` - New rows from BRONZE
2. `existing_rows` - Historical rows from SILVER (if incremental)
3. `new_rows_with_hash` - Compute attribute_hash for new rows
4. `all_rows` - UNION of existing + new
5. `change_detection` - LAG to compare with previous hash
6. `actual_changes` - Filter to only rows with actual changes
7. `scd_windowing` - LEAD to compute effective_end_ts

**Attribute Hash Fields:**
```sql
md5(
    concat_ws(
        '|',
        coalesce(protocol_id, ''),
        coalesce(relationship_type, ''),
        coalesce(relationship_subtype, ''),
        coalesce(primary_contract_address, ''),
        coalesce(description, ''),
        coalesce(address_label, ''),
        coalesce(destination_chain_id, ''),
        coalesce(bridge_direction, ''),
        coalesce(cast(is_active as varchar), ''),
        coalesce(to_char(deprecated_date, 'YYYY-MM-DD'), ''),
        coalesce(source_system, '')
    )
) as attribute_hash
```

**Schema.yml:**
```yaml
version: 2

models:
  - name: silver_protocol_special_addresses_seed
    description: Silver layer with SCD Type 2 change tracking
    config:
      alias: protocol_special_addresses_seed
      database: SILVER
      schema: PROTOCOL_SPECIAL_ADDRESSES
    tests:
      - dbt_utils.unique_combination_of_columns:
          combination_of_columns:
            - special_address_id
            - effective_start_ts
    columns:
      - name: special_address_id
        tests:
          - not_null
      - name: effective_start_ts
        tests:
          - not_null
      - name: is_current
        tests:
          - not_null
```

---

## GOLD Layer

**File:** `models/dimensions/protocol_special_addresses/gold/gold_protocol_special_addresses.sql`

**Purpose:** Final published dimension table

**Config:**
```sql
{{ config(
    alias="protocol_special_addresses",
    materialized="incremental",
    unique_key="change_id",
    incremental_strategy="merge",
    database="GOLD",
    schema="PROTOCOL_SPECIAL_ADDRESSES"
) }}
```

**SQL:**
```sql
{{ config(
    alias="protocol_special_addresses",
    materialized="incremental",
    unique_key="change_id",
    incremental_strategy="merge",
    database="GOLD",
    schema="PROTOCOL_SPECIAL_ADDRESSES"
) }}

with combined_sources as (
    select *
    from {{ ref("silver_protocol_special_addresses_seed") }}
    {% if is_incremental() %}
        where change_id not in (select change_id from {{ this }})
    {% endif %}

    -- Future: UNION ALL with manual sources
    -- union all
    -- select * from {{ ref("silver_protocol_special_addresses_manual") }}
),
deduplicated as (
    select *
    from combined_sources
    qualify row_number() over (
        partition by special_address_id, effective_start_ts
        order by source_system
    ) = 1
)

select
    change_id,
    special_address_id,
    protocol_id,
    artemis_chain_id,
    chain,
    vm_type,
    primary_contract_address,
    special_address,
    relationship_type,
    relationship_subtype,
    destination_chain,
    destination_vm_type,
    destination_chain_id,
    bridge_direction,
    description,
    address_label,
    is_active,
    deprecated_date,
    source_system,
    source_identifier,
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
  - name: gold_protocol_special_addresses
    description: |
      Protocol special addresses tracking treasury, bridges, fee collectors, etc.

      SCD Type 2 dimension with historical tracking of relationship changes.

      Primary use cases:
      - Stablecoin treasury/reserve tracking
      - Cross-chain bridge identification
      - Fee collector monitoring
      - Multisig tracking
    config:
      alias: protocol_special_addresses
      database: GOLD
      schema: PROTOCOL_SPECIAL_ADDRESSES
    tests:
      - dbt_utils.unique_combination_of_columns:
          combination_of_columns:
            - special_address_id
            - effective_start_ts
    columns:
      - name: change_id
        description: Unique identifier for each change (SCD Type 2 PK)
        tests:
          - not_null
          - unique
      - name: special_address_id
        description: Composite business key (artemis_chain_id:protocol:special_address)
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
        description: FK to chains.artemis_chain_id (source chain)
        tests:
          - not_null
          - relationships:
              to: ref('gold_chains_metadata')
              field: artemis_chain_id
      - name: destination_chain_id
        description: FK to chains.artemis_chain_id (destination chain for bridges)
        tests:
          - relationships:
              to: ref('gold_chains_metadata')
              field: artemis_chain_id
      - name: special_address
        description: Lowercase special address
        tests:
          - not_null
      - name: relationship_type
        description: Type of relationship to protocol
        tests:
          - not_null
          - accepted_values:
              values: ['treasury', 'bridge', 'fee_collector', 'multisig', 'reserve', 'controller', 'pegkeeper', 'oft', 'deployer', 'admin', 'minter', 'burner']
      - name: is_current
        description: Whether this is the current version (SCD Type 2)
        tests:
          - not_null
```

---

## Build Order

### Step 1: Data Extraction (PREREQUISITE)
```bash
# Extract special addresses from legacy
python3 dbt_scripts/extract_stablecoin_special_addresses.py
```

**Expected:** `protocol_special_addresses_seed.csv` created

### Step 2: Seed Registration
```bash
# Ensure seed is registered in dbt_project.yml
```

### Step 3: Build RAW
```bash
dbt run --select raw_protocol_special_addresses_seed
```

### Step 4: Build BRONZE (with chains JOIN)
```bash
dbt run --select bronze_protocol_special_addresses_seed
```

**Validation:** Check special_address_id format and destination_chain_id for bridges

### Step 5: Build SILVER (SCD Type 2)
```bash
dbt run --select silver_protocol_special_addresses_seed
```

### Step 6: Build GOLD
```bash
dbt run --select gold_protocol_special_addresses
```

### Step 7: Run Tests
```bash
dbt test --select gold_protocol_special_addresses
```

---

## Validation Queries

### Check Special Address Distribution
```sql
SELECT
    relationship_type,
    relationship_subtype,
    COUNT(*) as address_count,
    COUNT(DISTINCT protocol_id) as unique_protocols
FROM GOLD.PROTOCOL_SPECIAL_ADDRESSES.protocol_special_addresses
WHERE is_current = true
GROUP BY relationship_type, relationship_subtype
ORDER BY address_count DESC;
```

### Check Bridge Coverage
```sql
SELECT
    source.chain as source_chain,
    dest.chain as destination_chain,
    sa.bridge_direction,
    COUNT(DISTINCT sa.protocol_id) as protocols,
    COUNT(*) as bridge_addresses
FROM GOLD.PROTOCOL_SPECIAL_ADDRESSES.protocol_special_addresses sa
JOIN GOLD.CHAINS_METADATA.chains source
    ON sa.artemis_chain_id = source.artemis_chain_id
    AND source.is_current = true
LEFT JOIN GOLD.CHAINS_METADATA.chains dest
    ON sa.destination_chain_id = dest.artemis_chain_id
    AND dest.is_current = true
WHERE sa.relationship_type = 'bridge'
  AND sa.is_current = true
GROUP BY source.chain, dest.chain, sa.bridge_direction
ORDER BY protocols DESC;
```

### Validate FK Relationships
```sql
-- Check all special addresses have valid protocol
SELECT COUNT(*) as orphan_count
FROM GOLD.PROTOCOL_SPECIAL_ADDRESSES.protocol_special_addresses sa
LEFT JOIN GOLD.PROTOCOLS.protocols p
    ON sa.protocol_id = p.protocol_id
    AND p.is_current = true
WHERE sa.is_current = true
  AND p.protocol_id IS NULL;
-- Expected: 0
```

---

## Success Criteria

- ✅ All extracted special addresses loaded
- ✅ FK to protocols valid (no orphans)
- ✅ FK to chains valid (no orphans)
- ✅ Bridge addresses have valid destination_chain_id
- ✅ special_address_id format correct
- ✅ All addresses lowercase
- ✅ SCD Type 2 working
- ✅ All tests passing

---

## Future Enhancements

1. **Automated discovery**: Monitor on-chain events for new treasury/bridge addresses
2. **Relationship validation**: Cross-reference with on-chain controller/admin contracts
3. **Historical tracking**: Track balance changes in treasury addresses
4. **Bridge flow tracking**: Link to actual bridge transaction volumes

---

**Status:** Ready to build after protocol_contracts is complete
**Estimated Time:** 1-2 days (plus data extraction)
**Dependencies:** protocols, chains, protocol_contracts (optional FK)
**Next Step:** Extract special addresses from legacy (Phase 2 Task 2.2)
