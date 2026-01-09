# Applications → Protocols Refactor Development Plan

**Date:** 2026-01-05
**Last Updated:** 2026-01-05 (Phase 1 Complete)
**Status:** Phase 1 Complete, Phase 2 In Progress
**Owner:** Data Engineering
**Objective:** Refactor `applications` (formerly `dim_applications`) to `protocols` and build protocol contract registry for unified stablecoin and protocol tracking

**IMPORTANT:** Removing `dim_` prefix from all dimension tables for modern naming conventions

---

## Executive Summary

Transform the application-centric dimension model into a protocol-centric registry that supports:
1. **Token protocols** (stablecoins, governance tokens, wrapped assets)
2. **DeFi applications** (Uniswap, Aave, Compound)
3. **Infrastructure** (bridges, oracles, indexers)
4. **DAOs** (governance organizations)

The refactor introduces two new child tables (`protocol_contracts` and `protocol_special_addresses`) that enable chain-specific contract tracking while preserving the existing application metadata in a renamed parent table.

**Key Design Decisions:**
- ✅ **Natural keys in seeds**: `protocol`, `chain`, `vm_type` (not surrogate keys)
- ✅ **JOIN to chains**: `artemis_chain_id` generated via JOIN (single source of truth)
- ✅ **No `dim_` prefix**: Modern naming convention (`protocols`, not `protocols`)
- ✅ **222 contracts extracted**: Stablecoin contracts from 19 chains migrated
- ✅ **Zero unmapped symbols**: All protocols mapped (including 12 Mento/Celo currencies)

---

## Architecture Overview

### Current State (Applications)
```
applications (gold) [formerly dim_applications]
├─ application_id (PK)
├─ category_code
├─ app_name
├─ coingecko_id
└─ SCD Type 2 fields

Usage: Application metadata only, no contract/chain tracking
```

### Target State (Protocols)
```
protocols (parent, renamed from applications)
├─ protocol_id (PK, renamed from application_id)
├─ protocol_type (NEW: 'token', 'defi_app', 'bridge', 'dao')
├─ protocol_name (renamed from app_name)
├─ aliases (NEW: JSON array for fuzzy matching)
├─ protocol_name_clean (NEW: normalized name)
├─ source_system (NEW: data lineage)
├─ legacy_artemis_application_id (NEW: FK to legacy table)
└─ SCD Type 2 fields

protocol_contracts (child, NEW) [no dim_ prefix]
├─ contract_id (PK: artemis_chain_id:contract_address)
├─ protocol_id (FK to protocols)
├─ artemis_chain_id (FK to chains, JOINed in BRONZE)
├─ chain (natural key for queries)
├─ vm_type (natural key for validation)
├─ contract_address
├─ contract_type ('token', 'router', 'pool', etc.)
└─ SCD Type 2 fields

protocol_special_addresses (child, NEW) [no dim_ prefix]
├─ special_address_id (PK: artemis_chain_id:protocol_id:special_address)
├─ protocol_id (FK to protocols)
├─ artemis_chain_id (JOINed from chains)
├─ chain (natural key)
├─ special_address
├─ relationship_type ('treasury', 'bridge', 'fee_collector')
└─ SCD Type 2 fields
```

---

## Phase 1: Schema Design & Alignment ✅ COMPLETED

**Status:** ✅ Complete (2026-01-05)
**Deliverables:**
- ✅ Comprehensive schema specification document created
- ✅ Natural key design documented (protocol, chain, vm_type)
- ✅ JOIN pattern to chains established (single source of truth for artemis_chain_id)
- ✅ 222 stablecoin contracts extracted from 19 chains
- ✅ protocol_contracts_seed.csv generated with zero unmapped symbols
- ✅ Mento protocol mapping added (12 Celo currency stablecoins)

**Files Created:**
- `/documentation/plans/PROTOCOL_DIMENSIONS_SCHEMA_SPECIFICATION.md`
- `/documentation/analyses/STABLECOIN_CONTRACT_EXTRACTION_SUMMARY.md`
- `/models/dimensions/protocol_contracts/seeds/protocol_contracts_seed.csv`
- `/dbt_scripts/extract_stablecoin_contracts.py`

---

### Task 1.1: Finalize `protocols` Schema ✅

**Status:** ✅ Complete

**Objective:** Define complete schema incorporating foxxed learnings

**Schema Changes:**

#### RENAMED FIELDS
- `application_id` → `protocol_id`
- `application_sk` → `protocol_sk`
- `app_name` → `protocol_name` (consider keeping `app_name` as alias for UI compatibility)

#### NEW FIELDS (From Foxxed)
```sql
-- Identity & Naming
protocol_name_clean: VARCHAR,              -- Normalized name for matching (NEW from foxxed)
aliases: VARIANT,                          -- JSON array of alternative names (NEW from foxxed)

-- Classification
protocol_type: VARCHAR,                    -- 'token', 'defi_app', 'bridge', 'dao', 'infrastructure' (NEW)

-- Data Lineage (NEW from foxxed)
source_system: VARCHAR,                    -- 'seed', 'manual', 'automated_discovery', 'foxxed'
source_identifier: VARCHAR,                -- Original ID from source system
first_observed_run_id: VARCHAR,            -- FK to run/pipeline that added this (foxxed pattern)
first_observed_date: DATE,                 -- When first added to system (foxxed pattern)

-- Flexible Metadata (NEW from foxxed)
metadata_json: VARIANT,                    -- Protocol-specific metadata (CoinGecko data, external IDs, etc.)

-- Legacy Mapping
legacy_artemis_application_id: VARCHAR,    -- Maps to old dim_all_apps_gold.artemis_application_id
```

#### EXISTING FIELDS (Keep As-Is)
```sql
category_code: VARCHAR,                    -- 'stablecoin', 'dex', 'lending', 'nft_app'
sub_category_code: VARCHAR,
coingecko_id: VARCHAR,
ecosystem_id: INTEGER,
defillama_protocol_id: INTEGER,
is_visible: BOOLEAN,
token_symbol: VARCHAR,
icon_url: VARCHAR,
description: VARCHAR,
website_url: VARCHAR,
github_url: VARCHAR,
x_handle: VARCHAR,
discord_handle: VARCHAR,
developer_org: VARCHAR,
developer_contact_email: VARCHAR,
developer_contact_x: VARCHAR,
last_updated_by: VARCHAR,

-- SCD Type 2
effective_start_ts: TIMESTAMP,
effective_end_ts: TIMESTAMP,
is_current: BOOLEAN,
source_rank: INTEGER,
ingested_at: TIMESTAMP,
attribute_hash: VARCHAR
```

**Protocol Type Values:**
- `'token'` - Stablecoins, governance tokens, wrapped assets (USDC, UNI, WETH)
- `'defi_app'` - DeFi applications with UI (Uniswap, Aave, Compound)
- `'bridge'` - Cross-chain bridges (Stargate, Wormhole, Relay)
- `'dao'` - Governance DAOs (MakerDAO, Uniswap DAO)
- `'nft_collection'` - NFT projects (CryptoPunks, BAYC)
- `'infrastructure'` - Chain infrastructure (oracles, indexers, wallets)
- `'cefi'` - Centralized exchanges/services (Crypto.com, Binance)
- `'gaming'` - Gaming/metaverse applications
- `'social'` - Social/communication platforms

**Deliverables:**
- [ ] Finalized schema document with all field definitions
- [ ] Data type specifications (VARCHAR lengths, VARIANT structure)
- [ ] Validation rules (not-null constraints, enum values)
- [ ] Backward compatibility matrix (old column → new column mapping)

---

### Task 1.2: Design `protocol_contracts` Schema

**Objective:** Define contract registry schema

**Schema:**
```sql
{
  -- PRIMARY KEY
  contract_id: VARCHAR,                     -- PK: artemis_chain_id:contract_address

  -- FOREIGN KEYS
  protocol_id: VARCHAR,                     -- FK to protocols.protocol_id
  artemis_chain_id: VARCHAR,                -- FK to chains.artemis_chain_id

  -- CONTRACT IDENTIFICATION
  contract_address: VARCHAR,                -- Deployed contract (lowercased)
  contract_type: VARCHAR,                   -- 'token', 'router', 'pool', 'factory', 'vault', 'nft'
  contract_subtype: VARCHAR,                -- 'v2_router', 'v3_pool', 'lending_pool', 'erc20', 'erc721'

  -- TOKEN-SPECIFIC FIELDS (null for non-tokens)
  token_symbol: VARCHAR,
  token_name: VARCHAR,
  decimals: INTEGER,

  -- DEPLOYMENT INFO
  deployment_block: BIGINT,
  deployment_date: DATE,
  deployment_tx_hash: VARCHAR,
  deployer_address: VARCHAR,

  -- CONTRACT METADATA
  description: VARCHAR,
  is_proxy: BOOLEAN,
  implementation_address: VARCHAR,

  -- STATUS
  is_active: BOOLEAN,
  deprecated_date: DATE,
  replacement_contract_id: VARCHAR,         -- FK to replacement contract

  -- SCD TYPE 2
  effective_start_ts: TIMESTAMP,
  effective_end_ts: TIMESTAMP,
  is_current: BOOLEAN,

  -- AUDIT (foxxed pattern)
  source_system: VARCHAR,                   -- 'seed', 'manual', 'automated_discovery'
  source_identifier: VARCHAR,
  first_observed_run_id: VARCHAR,
  ingested_at: TIMESTAMP,
  updated_at: TIMESTAMP,
  attribute_hash: VARCHAR
}
```

**Contract Type Values:**
- `'token'` - ERC-20/721/1155 token contracts
- `'router'` - DEX router contracts (Uniswap Router, SushiSwap Router)
- `'pool'` - Liquidity pools (Uniswap V3 Pool, Curve Pool)
- `'factory'` - Factory contracts (Uniswap Factory)
- `'vault'` - Vault contracts (Yearn Vault, Aave Vault)
- `'lending_pool'` - Lending pool contracts (Aave Pool, Compound cToken)
- `'staking'` - Staking contracts
- `'nft'` - NFT collection contracts
- `'governance'` - Governance contracts (Timelock, Governor)
- `'bridge'` - Bridge contracts

**Deliverables:**
- [ ] Finalized schema document
- [ ] Contract type taxonomy (complete list with examples)
- [ ] Validation rules and constraints

---

### Task 1.3: Design `protocol_special_addresses` Schema

**Objective:** Define special addresses schema (treasury, bridges, fee collectors)

**Schema:**
```sql
{
  -- PRIMARY KEY
  special_address_id: VARCHAR,              -- PK: artemis_chain_id:protocol_id:special_address

  -- FOREIGN KEYS
  protocol_id: VARCHAR,                     -- FK to protocols.protocol_id
  artemis_chain_id: VARCHAR,                -- FK to chains.artemis_chain_id
  primary_contract_address: VARCHAR,        -- FK to protocol_contracts (optional)

  -- ADDRESS IDENTIFICATION
  special_address: VARCHAR,                 -- The special address (lowercased)
  relationship_type: VARCHAR,               -- 'treasury', 'bridge', 'fee_collector', 'multisig'
  relationship_subtype: VARCHAR,            -- 'canonical_bridge', 'wormhole', 'pegkeeper'

  -- BRIDGE-SPECIFIC FIELDS (null for non-bridges)
  destination_chain_id: VARCHAR,            -- FK to chains
  bridge_direction: VARCHAR,                -- 'inbound', 'outbound', 'bidirectional'

  -- METADATA
  description: VARCHAR,
  address_label: VARCHAR,                   -- Short label (e.g., "USDT Treasury")

  -- STATUS
  is_active: BOOLEAN,
  deprecated_date: DATE,

  -- SCD TYPE 2
  effective_start_ts: TIMESTAMP,
  effective_end_ts: TIMESTAMP,
  is_current: BOOLEAN,

  -- AUDIT
  source_system: VARCHAR,
  source_identifier: VARCHAR,
  first_observed_run_id: VARCHAR,
  ingested_at: TIMESTAMP,
  updated_at: TIMESTAMP,
  attribute_hash: VARCHAR
}
```

**Relationship Type Values:**
- `'treasury'` - Protocol treasury/reserve address
- `'bridge'` - Cross-chain bridge contract
- `'fee_collector'` - Fee collection address
- `'multisig'` - Governance multisig
- `'reserve'` - Reserve/backing address (for stablecoins)
- `'controller'` - Controller contract
- `'pegkeeper'` - Peg stability mechanism (Curve crvUSD)
- `'oft'` - Omnichain Fungible Token address (LayerZero)
- `'deployer'` - Contract deployer address
- `'admin'` - Admin/owner address

**Deliverables:**
- [ ] Finalized schema document
- [ ] Relationship type taxonomy with examples
- [ ] Bridge-specific field usage guidelines

---

## Phase 2: Data Migration & Seed Creation

### Task 2.1: Extract Stablecoin Contract Data from Legacy

**Objective:** Extract all stablecoin contract addresses from legacy VALUES statements

**Source Files to Parse:**
```
dbt/models/staging/ethereum/fact_ethereum_stablecoin_contracts.sql
dbt/models/staging/arbitrum/fact_arbitrum_stablecoin_contracts.sql
dbt/models/staging/polygon/fact_polygon_stablecoin_contracts.sql
dbt/models/staging/avalanche/fact_avalanche_stablecoin_contracts.sql
dbt/models/staging/base/fact_base_stablecoin_contracts.sql
dbt/models/staging/optimism/fact_optimism_stablecoin_contracts.sql
dbt/models/staging/bsc/fact_bsc_stablecoin_contracts.sql
dbt/models/staging/kaia/fact_kaia_stablecoin_contracts.sql
... (all chains with stablecoin_contracts models)
```

**Extraction Script:**
```python
# dbt_scripts/extract_stablecoin_metadata.py
import glob
import re
import csv
from typing import List, Dict

def extract_contracts() -> List[Dict]:
    """Extract stablecoin contracts from legacy VALUES statements."""
    contracts = []

    for file in glob.glob("dbt/models/staging/*/fact_*_stablecoin_contracts.sql"):
        chain = extract_chain_from_path(file)

        with open(file, 'r') as f:
            content = f.read()

        # Parse VALUES statement
        # Expected format: VALUES ('symbol', '0xaddress', decimals, 'coingecko_id', initial_supply)
        values_matches = re.findall(
            r"\('([^']+)',\s*'(0x[a-fA-F0-9]+)',\s*(\d+),\s*'([^']*)',\s*(\d+)\)",
            content
        )

        for match in values_matches:
            symbol, address, decimals, coingecko_id, initial_supply = match
            contracts.append({
                'chain': chain,
                'contract_address': address.lower(),
                'token_symbol': symbol,
                'decimals': int(decimals),
                'coingecko_id': coingecko_id or None,
                'initial_supply': int(initial_supply),
                'contract_type': 'token',
                'contract_subtype': 'erc20'
            })

    return contracts

def map_to_protocols(contracts: List[Dict]) -> List[Dict]:
    """Map stablecoin contracts to protocol_id."""
    # Load existing applications seed to get protocol mappings
    # Map: symbol → protocol_id (e.g., 'USDC' → 'circle', 'USDT' → 'tether')

    symbol_to_protocol = {
        'USDC': 'circle',
        'USDT': 'tether',
        'DAI': 'dai',
        'BUSD': 'busd',
        'USDD': 'tron_dao',
        'FRAX': 'frax',
        # ... build complete mapping from seed
    }

    for contract in contracts:
        contract['protocol_id'] = symbol_to_protocol.get(
            contract['token_symbol'],
            contract['token_symbol'].lower()  # fallback
        )

    return contracts

def extract_chain_metadata() -> Dict[str, str]:
    """Map legacy chain names to artemis_chain_id."""
    # Query chains or hardcode mappings
    return {
        'ethereum': 'eip155:1',
        'polygon': 'eip155:137',
        'arbitrum': 'eip155:42161',
        'optimism': 'eip155:10',
        'base': 'eip155:8453',
        'bsc': 'eip155:56',
        'avalanche': 'eip155:43114',
        'kaia': 'eip155:8217',
        # ... complete mapping
    }

def write_seed_csv(contracts: List[Dict], output_path: str):
    """Write contracts to seed CSV."""
    fieldnames = [
        'protocol_id', 'artemis_chain_id', 'contract_address',
        'contract_type', 'contract_subtype', 'token_symbol', 'token_name',
        'decimals', 'deployment_block', 'deployment_date', 'is_active',
        'description', 'source_system'
    ]

    with open(output_path, 'w', newline='') as f:
        writer = csv.DictWriter(f, fieldnames=fieldnames)
        writer.writeheader()
        writer.writerows(contracts)

if __name__ == "__main__":
    contracts = extract_contracts()
    contracts = map_to_protocols(contracts)
    chain_mappings = extract_chain_metadata()

    # Add artemis_chain_id to each contract
    for contract in contracts:
        contract['artemis_chain_id'] = chain_mappings[contract['chain']]
        contract['source_system'] = 'legacy_migration'

    write_seed_csv(
        contracts,
        'nextgen_dbt/seeds/protocol_contracts_seed.csv'
    )

    print(f"Extracted {len(contracts)} contracts from legacy models")
```

**Deliverables:**
- [ ] Python extraction script
- [ ] `protocol_contracts_seed.csv` (stablecoins only)
- [ ] Validation report (contracts extracted vs expected)

---

### Task 2.2: Extract Stablecoin Special Addresses from Legacy

**Objective:** Extract premint and bridge addresses from legacy models

**Source Files:**
```
dbt/models/staging/ethereum/fact_ethereum_stablecoin_premint_addresses.sql
dbt/models/staging/ethereum/fact_ethereum_stablecoin_bridge_addresses.sql
... (similar for other chains)
```

**Extraction Script:**
```python
# dbt_scripts/extract_stablecoin_special_addresses.py

def extract_premint_addresses() -> List[Dict]:
    """Extract premint addresses from legacy models."""
    addresses = []

    for file in glob.glob("dbt/models/staging/*/fact_*_stablecoin_premint_addresses.sql"):
        chain = extract_chain_from_path(file)

        with open(file, 'r') as f:
            content = f.read()

        # Parse VALUES: ('contract_address', 'premint_address', 'type', 'description')
        matches = re.findall(
            r"\('(0x[a-fA-F0-9]+)',\s*'(0x[a-fA-F0-9]+)',\s*'([^']+)',\s*'([^']*)'\)",
            content
        )

        for match in matches:
            contract, premint, premint_type, desc = match
            addresses.append({
                'chain': chain,
                'primary_contract_address': contract.lower(),
                'special_address': premint.lower(),
                'relationship_type': 'treasury',
                'relationship_subtype': premint_type,
                'description': desc
            })

    return addresses

def extract_bridge_addresses() -> List[Dict]:
    """Extract bridge addresses from legacy models."""
    addresses = []

    for file in glob.glob("dbt/models/staging/*/fact_*_stablecoin_bridge_addresses.sql"):
        chain = extract_chain_from_path(file)

        with open(file, 'r') as f:
            content = f.read()

        # Parse VALUES: ('contract_address', 'bridge_address', 'bridge_type', 'dest_chain', 'description')
        matches = re.findall(
            r"\('(0x[a-fA-F0-9]+)',\s*'(0x[a-fA-F0-9]+)',\s*'([^']+)',\s*'([^']*)',\s*'([^']*)'\)",
            content
        )

        for match in matches:
            contract, bridge, bridge_type, dest_chain, desc = match
            addresses.append({
                'chain': chain,
                'primary_contract_address': contract.lower(),
                'special_address': bridge.lower(),
                'relationship_type': 'bridge',
                'relationship_subtype': bridge_type,
                'destination_chain': dest_chain,
                'description': desc
            })

    return addresses
```

**Deliverables:**
- [ ] Python extraction script
- [ ] `protocol_special_addresses_seed.csv` (stablecoins only)
- [ ] Validation report

---

### Task 2.3: Add Aliases and Normalized Names to Protocols Seed

**Objective:** Enrich existing applications seed with foxxed-inspired fields

**Approach:**
1. Load current `dim_applications_seed.csv`
2. For each application:
   - Generate `protocol_name_clean` (lowercase, no special chars, spaces→underscores)
   - Add common `aliases` (e.g., Uniswap → ["Uniswap", "UniswapV3", "UNI"])
   - Set `protocol_type` based on `category_code`
   - Add `source_system` = 'legacy_seed'
3. Write enhanced seed

**Protocol Type Mapping:**
```python
def infer_protocol_type(category_code: str) -> str:
    """Map category_code to protocol_type."""
    mapping = {
        'stablecoin': 'token',
        'token': 'token',
        'dex': 'defi_app',
        'amm': 'defi_app',
        'lending': 'defi_app',
        'perpetuals': 'defi_app',
        'bridge': 'bridge',
        'cross_chain_bridge': 'bridge',
        'dao': 'dao',
        'nft_app': 'nft_collection',
        'nft_marketplace': 'defi_app',
        'gaming': 'gaming',
        'metaverse': 'gaming',
        'social': 'social',
        'cefi': 'cefi',
        'cex': 'cefi',
        'infrastructure': 'infrastructure',
    }
    return mapping.get(category_code, 'defi_app')  # default to defi_app

def generate_aliases(protocol_name: str, symbol: str) -> List[str]:
    """Generate common aliases for protocol."""
    aliases = [protocol_name]

    # Add symbol if present
    if symbol:
        aliases.append(symbol.upper())
        aliases.append(symbol.lower())

    # Add variations
    # Remove spaces
    aliases.append(protocol_name.replace(' ', ''))
    # Remove "Protocol" suffix
    aliases.append(protocol_name.replace(' Protocol', ''))

    return list(set(aliases))  # deduplicate

def clean_protocol_name(name: str) -> str:
    """Generate normalized protocol name."""
    return re.sub(r'[^a-z0-9_]', '', name.lower().replace(' ', '_'))
```

**Deliverables:**
- [ ] Enhanced seed file with aliases, protocol_name_clean, protocol_type
- [ ] Documentation of alias generation rules

---

## Phase 3: Directory & File Structure Setup

### Task 3.1: Create New Directory Structure

**Objective:** Set up directories for protocol contract and special address dimensions

**Structure:**
```
nextgen_dbt/models/dimensions/
├── protocols/                          # Renamed from applications/
│   ├── README.md                       # Updated documentation
│   ├── seeds/
│   │   ├── protocols_seed.csv      # Enhanced from dim_applications_seed.csv
│   │   └── schema.yml
│   ├── raw/
│   │   ├── raw_protocols_seed.sql
│   │   ├── raw_protocols_manual.sql
│   │   └── schema.yml
│   ├── bronze/
│   │   ├── bronze_protocols_seed.sql
│   │   ├── bronze_protocols_manual.sql
│   │   └── schema.yml
│   ├── silver/
│   │   ├── silver_protocols_seed.sql
│   │   ├── silver_protocols_manual.sql
│   │   └── schema.yml
│   └── gold/
│       ├── protocols.sql           # Renamed from dim_applications.sql
│       └── schema.yml
│
├── protocol_contracts/                 # NEW
│   ├── README.md
│   ├── seeds/
│   │   ├── protocol_contracts_seed.csv
│   │   └── schema.yml
│   ├── raw/
│   │   ├── raw_protocol_contracts_seed.sql
│   │   ├── raw_protocol_contracts_manual.sql (future)
│   │   └── schema.yml
│   ├── bronze/
│   │   ├── bronze_protocol_contracts_seed.sql
│   │   ├── bronze_protocol_contracts_manual.sql (future)
│   │   └── schema.yml
│   ├── silver/
│   │   ├── silver_protocol_contracts_seed.sql
│   │   ├── silver_protocol_contracts_manual.sql (future)
│   │   └── schema.yml
│   └── gold/
│       ├── protocol_contracts.sql
│       └── schema.yml
│
└── protocol_special_addresses/         # NEW
    ├── README.md
    ├── seeds/
    │   ├── protocol_special_addresses_seed.csv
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
        ├── protocol_special_addresses.sql
        └── schema.yml
```

**Deliverables:**
- [ ] Directory structure created
- [ ] README.md for each dimension folder
- [ ] schema.yml templates for each layer

---

### Task 3.2: Rename Applications → Protocols Files

**Objective:** Rename all files and refs in existing applications directory

**File Renames:**
```bash
# Models
mv raw_applications_seed.sql → raw_protocols_seed.sql
mv raw_applications_manual.sql → raw_protocols_manual.sql
mv bronze_applications_seed.sql → bronze_protocols_seed.sql
mv bronze_applications_manual.sql → bronze_protocols_manual.sql
mv silver_applications_seed.sql → silver_protocols_seed.sql
mv silver_applications_manual.sql → silver_protocols_manual.sql
mv dim_applications.sql → protocols.sql

# Seeds
mv dim_applications_seed.csv → protocols_seed.csv

# Directory
mv applications/ → protocols/
```

**Internal Ref Updates:**
```sql
-- Update all {{ ref("raw_applications_seed") }} → {{ ref("raw_protocols_seed") }}
-- Update all {{ ref("bronze_applications_seed") }} → {{ ref("bronze_protocols_seed") }}
-- etc.
```

**Deliverables:**
- [ ] All files renamed
- [ ] All internal refs updated
- [ ] Git history preserved (use `git mv`)

---

## Phase 4: Schema Implementation

### Task 4.1: Refactor `protocols` Schema

**Objective:** Update all protocol models with new schema fields

**Changes Required:**

#### 4.1.1 Update Seed File Schema
Add new columns to `protocols_seed.csv`:
```csv
protocol_id,protocol_name,protocol_name_clean,aliases,protocol_type,category_code,sub_category_code,legacy_artemis_application_id,coingecko_id,ecosystem_id,defillama_protocol_id,is_visible,token_symbol,icon_url,description,website_url,github_url,x_handle,discord_handle,developer_org,developer_contact_email,developer_contact_x,last_updated_by,source_system,source_identifier,metadata_json
```

#### 4.1.2 Update RAW Layer
```sql
-- raw/raw_protocols_seed.sql
select
    PROTOCOL_ID::varchar(16777216) as protocol_id,
    PROTOCOL_NAME::varchar(16777216) as protocol_name,
    PROTOCOL_NAME_CLEAN::varchar(16777216) as protocol_name_clean,
    PARSE_JSON(ALIASES) as aliases,  -- Parse JSON string to VARIANT
    PROTOCOL_TYPE::varchar(16777216) as protocol_type,
    -- ... existing fields ...
    LEGACY_ARTEMIS_APPLICATION_ID::varchar(16777216) as legacy_artemis_application_id,
    SOURCE_SYSTEM::varchar(16777216) as source_system,
    SOURCE_IDENTIFIER::varchar(16777216) as source_identifier,
    PARSE_JSON(METADATA_JSON) as metadata_json,
    -- ... rest of fields
from {{ source("nextgen_dbt", "protocols_seed") }}
```

#### 4.1.3 Update BRONZE Layer
```sql
-- bronze/bronze_protocols_seed.sql
select
    protocol_id,
    protocol_name,
    protocol_name_clean,
    aliases,
    protocol_type,
    -- ... existing transformations ...
    legacy_artemis_application_id,
    source_system,
    source_identifier,
    metadata_json,
    current_timestamp::timestamp_ntz as observed_at
from {{ ref("raw_protocols_seed") }}
```

#### 4.1.4 Update SILVER Layer
Add new fields to attribute hash computation:
```sql
-- silver/silver_protocols_seed.sql
md5(
    concat_ws(
        '|',
        coalesce(protocol_id, ''),
        coalesce(protocol_name, ''),
        coalesce(protocol_name_clean, ''),
        coalesce(to_json(aliases)::varchar, ''),
        coalesce(protocol_type, ''),
        coalesce(category_code, ''),
        -- ... rest of fields ...
        coalesce(source_system, ''),
        coalesce(to_json(metadata_json)::varchar, '')
    )
) as attribute_hash
```

#### 4.1.5 Update GOLD Layer
```sql
-- gold/protocols.sql
select
    change_id,
    protocol_sk,  -- RENAMED FROM application_sk
    protocol_id,  -- RENAMED FROM application_id
    protocol_name,
    protocol_name_clean,
    aliases,
    protocol_type,
    category_code,
    -- ... all fields ...
    legacy_artemis_application_id,
    source_system,
    source_identifier,
    metadata_json,
    -- SCD Type 2 fields
    effective_start_ts,
    effective_end_ts,
    is_current,
    source_rank,
    ingested_at,
    attribute_hash
from deduplicated
```

**Deliverables:**
- [ ] Updated RAW models
- [ ] Updated BRONZE models
- [ ] Updated SILVER models
- [ ] Updated GOLD models
- [ ] Updated schema.yml for all layers

---

### Task 4.2: Build `protocol_contracts` Pipeline

**Objective:** Create full RAW → BRONZE → SILVER → GOLD pipeline for protocol contracts

#### 4.2.1 RAW Layer
```sql
-- raw/raw_protocol_contracts_seed.sql
{{ config(
    alias="raw_protocol_contracts_seed",
    materialized="view"
) }}

select
    PROTOCOL_ID::varchar(16777216) as protocol_id,
    ARTEMIS_CHAIN_ID::varchar(16777216) as artemis_chain_id,
    CONTRACT_ADDRESS::varchar(16777216) as contract_address,
    CONTRACT_TYPE::varchar(16777216) as contract_type,
    CONTRACT_SUBTYPE::varchar(16777216) as contract_subtype,
    TOKEN_SYMBOL::varchar(16777216) as token_symbol,
    TOKEN_NAME::varchar(16777216) as token_name,
    DECIMALS::number(38,0) as decimals,
    DEPLOYMENT_BLOCK::number(38,0) as deployment_block,
    DEPLOYMENT_DATE::date as deployment_date,
    DEPLOYMENT_TX_HASH::varchar(16777216) as deployment_tx_hash,
    DEPLOYER_ADDRESS::varchar(16777216) as deployer_address,
    DESCRIPTION::varchar(16777216) as description,
    IS_PROXY::boolean as is_proxy,
    IMPLEMENTATION_ADDRESS::varchar(16777216) as implementation_address,
    IS_ACTIVE::boolean as is_active,
    SOURCE_SYSTEM::varchar(16777216) as source_system,
    SOURCE_IDENTIFIER::varchar(16777216) as source_identifier
from {{ source("nextgen_dbt", "protocol_contracts_seed") }}
```

#### 4.2.2 BRONZE Layer
```sql
-- bronze/bronze_protocol_contracts_seed.sql
{{ config(
    alias="bronze_protocol_contracts_seed",
    materialized="incremental",
    unique_key=["contract_id", "observed_at"],
    incremental_strategy="merge"
) }}

select
    -- Generate contract_id
    concat(artemis_chain_id, ':', contract_address) as contract_id,

    -- Foreign keys
    protocol_id,
    artemis_chain_id,

    -- Contract identification
    lower(contract_address) as contract_address,
    contract_type,
    contract_subtype,

    -- Token fields
    token_symbol,
    token_name,
    decimals,

    -- Deployment info
    deployment_block,
    deployment_date,
    deployment_tx_hash,
    lower(deployer_address) as deployer_address,

    -- Metadata
    description,
    is_proxy,
    lower(implementation_address) as implementation_address,

    -- Status
    is_active,
    null::date as deprecated_date,
    null::varchar as replacement_contract_id,

    -- Audit
    source_system,
    source_identifier,
    null::varchar as first_observed_run_id,  -- TODO: populate from pipeline
    current_timestamp::timestamp_ntz as observed_at,
    current_timestamp::timestamp_ntz as ingested_at

from {{ ref("raw_protocol_contracts_seed") }}
```

#### 4.2.3 SILVER Layer (SCD Type 2)
```sql
-- silver/silver_protocol_contracts_seed.sql
{{ config(
    alias="silver_protocol_contracts_seed",
    materialized="incremental",
    unique_key="change_id",
    incremental_strategy="merge"
) }}

with bronze_source as (
    select *
    from {{ ref("bronze_protocol_contracts_seed") }}
    {% if is_incremental() %}
        where observed_at > (select max(ingested_at) from {{ this }})
    {% endif %}
),
with_hash as (
    select
        *,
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
                coalesce(description, ''),
                coalesce(cast(is_proxy as varchar), ''),
                coalesce(implementation_address, ''),
                coalesce(cast(is_active as varchar), ''),
                coalesce(source_system, '')
            )
        ) as attribute_hash,
        -- Change ID (unique per version)
        md5(
            concat_ws(
                '|',
                coalesce(contract_id, ''),
                coalesce(to_char(observed_at, 'YYYY-MM-DDTHH24:MI:SS.FF6'), ''),
                source_system
            )
        ) as change_id,
        observed_at as change_ts
    from bronze_source
),
change_detection as (
    select
        *,
        lag(attribute_hash) over (
            partition by contract_id
            order by change_ts
        ) as previous_hash
    from with_hash
),
actual_changes as (
    select *
    from change_detection
    where previous_hash is null or attribute_hash <> previous_hash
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
    change_id,
    contract_id,
    protocol_id,
    artemis_chain_id,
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
    attribute_hash
from scd_windowing
```

#### 4.2.4 GOLD Layer
```sql
-- gold/protocol_contracts.sql
{{ config(
    alias="protocol_contracts",
    materialized="incremental",
    unique_key="change_id",
    incremental_strategy="merge"
) }}

select
    change_id,
    contract_id,
    protocol_id,
    artemis_chain_id,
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
from {{ ref("silver_protocol_contracts_seed") }}
{% if is_incremental() %}
    where change_id not in (select change_id from {{ this }})
{% endif %}
```

**Deliverables:**
- [ ] RAW layer model
- [ ] BRONZE layer model
- [ ] SILVER layer model (with SCD Type 2)
- [ ] GOLD layer model
- [ ] schema.yml for all layers
- [ ] README.md for protocol_contracts dimension

---

### Task 4.3: Build `protocol_special_addresses` Pipeline

**Objective:** Create full RAW → BRONZE → SILVER → GOLD pipeline for special addresses

**Structure:** Mirror the protocol_contracts pipeline structure (4.2.1 - 4.2.4)

**Key Differences:**
- Primary key: `artemis_chain_id:protocol_id:special_address`
- Include bridge-specific fields (destination_chain_id, bridge_direction)
- Handle relationship_type and relationship_subtype enums

**Deliverables:**
- [ ] RAW layer model
- [ ] BRONZE layer model
- [ ] SILVER layer model (with SCD Type 2)
- [ ] GOLD layer model
- [ ] schema.yml for all layers
- [ ] README.md for protocol_special_addresses dimension

---

## Phase 5: Testing & Validation

### Task 5.1: Unit Tests

**Objective:** Test each dimension layer independently

**Test Cases:**

#### Protocol Dimension Tests
```yaml
# tests/dimensions/protocols/test_protocols.yml
models:
  - name: protocols
    tests:
      - dbt_utils.unique_combination_of_columns:
          combination_of_columns:
            - protocol_id
            - effective_start_ts
      - dbt_utils.recency:
          field: effective_start_ts
          datepart: day
          interval: 30
    columns:
      - name: protocol_id
        tests:
          - not_null
      - name: protocol_type
        tests:
          - accepted_values:
              values: ['token', 'defi_app', 'bridge', 'dao', 'nft_collection', 'infrastructure', 'cefi', 'gaming', 'social']
      - name: is_current
        tests:
          - not_null
      - name: aliases
        tests:
          - not_null
          - dbt_utils.expression_is_true:
              expression: "array_size(aliases) > 0"
```

#### Protocol Contracts Tests
```yaml
# tests/dimensions/protocol_contracts/test_protocol_contracts.yml
models:
  - name: protocol_contracts
    tests:
      - dbt_utils.unique_combination_of_columns:
          combination_of_columns:
            - contract_id
            - effective_start_ts
      - dbt_utils.relationships:
          to: ref('protocols')
          field: protocol_id
      - dbt_utils.relationships:
          to: ref('chains')
          field: artemis_chain_id
    columns:
      - name: contract_id
        tests:
          - not_null
      - name: contract_address
        tests:
          - not_null
          - dbt_utils.expression_is_true:
              expression: "contract_address = lower(contract_address)"
      - name: contract_type
        tests:
          - accepted_values:
              values: ['token', 'router', 'pool', 'factory', 'vault', 'lending_pool', 'staking', 'nft', 'governance', 'bridge']
```

#### Protocol Special Addresses Tests
```yaml
# tests/dimensions/protocol_special_addresses/test_protocol_special_addresses.yml
models:
  - name: protocol_special_addresses
    tests:
      - dbt_utils.unique_combination_of_columns:
          combination_of_columns:
            - special_address_id
            - effective_start_ts
      - dbt_utils.relationships:
          to: ref('protocols')
          field: protocol_id
      - dbt_utils.relationships:
          to: ref('chains')
          field: artemis_chain_id
    columns:
      - name: relationship_type
        tests:
          - accepted_values:
              values: ['treasury', 'bridge', 'fee_collector', 'multisig', 'reserve', 'controller', 'pegkeeper', 'oft', 'deployer', 'admin']
```

**Deliverables:**
- [ ] Test YAML files for all dimensions
- [ ] Run all tests: `dbt test --select protocols+ protocol_contracts+ protocol_special_addresses+`

---

### Task 5.2: Integration Tests

**Objective:** Test relationships between dimensions

**Test Queries:**

#### Test 1: All Contracts Have Valid Protocol
```sql
-- Test: Every contract references a valid protocol
with orphan_contracts as (
    select c.*
    from {{ ref("protocol_contracts") }} c
    left join {{ ref("protocols") }} p
        on c.protocol_id = p.protocol_id
        and c.is_current = true
        and p.is_current = true
    where p.protocol_id is null
        and c.is_current = true
)
select count(*) as orphan_count
from orphan_contracts;
-- Expected: 0
```

#### Test 2: All Special Addresses Have Valid Chain
```sql
-- Test: Every special address references a valid chain
with invalid_chains as (
    select s.*
    from {{ ref("protocol_special_addresses") }} s
    left join {{ ref("chains") }} c
        on s.artemis_chain_id = c.artemis_chain_id
        and c.is_current = true
    where c.artemis_chain_id is null
        and s.is_current = true
)
select count(*) as invalid_chain_count
from invalid_chains;
-- Expected: 0
```

#### Test 3: Stablecoin Contracts Coverage
```sql
-- Test: All stablecoins have at least one contract
with stablecoin_protocols as (
    select protocol_id
    from {{ ref("protocols") }}
    where category_code = 'stablecoin'
        and is_current = true
),
protocols_with_contracts as (
    select distinct protocol_id
    from {{ ref("protocol_contracts") }}
    where is_current = true
)
select p.protocol_id
from stablecoin_protocols p
left join protocols_with_contracts c
    on p.protocol_id = c.protocol_id
where c.protocol_id is null;
-- Expected: 0 (all stablecoins should have contracts)
```

**Deliverables:**
- [ ] Integration test SQL scripts
- [ ] Test execution report

---

### Task 5.3: Data Quality Validation

**Objective:** Validate data quality and completeness

**Validation Queries:**

#### Validation 1: Stablecoin Contract Count
```sql
-- Compare legacy vs nextgen stablecoin contract counts
with legacy_counts as (
    select 'ethereum' as chain, count(*) as contract_count
    from dbt.staging.fact_ethereum_stablecoin_contracts

    union all

    select 'polygon' as chain, count(*) as contract_count
    from dbt.staging.fact_polygon_stablecoin_contracts

    -- ... all chains
),
nextgen_counts as (
    select
        c.chain,
        count(*) as contract_count
    from {{ ref("protocol_contracts") }} pc
    join {{ ref("chains") }} c
        on pc.artemis_chain_id = c.artemis_chain_id
        and c.is_current = true
    join {{ ref("protocols") }} p
        on pc.protocol_id = p.protocol_id
        and p.category_code = 'stablecoin'
        and p.is_current = true
    where pc.is_current = true
    group by c.chain
)
select
    l.chain,
    l.contract_count as legacy_count,
    n.contract_count as nextgen_count,
    l.contract_count - n.contract_count as difference
from legacy_counts l
left join nextgen_counts n using (chain)
order by abs(difference) desc;
-- Expected: difference = 0 for all chains
```

#### Validation 2: Protocol Type Distribution
```sql
-- Validate protocol_type values
select
    protocol_type,
    count(*) as protocol_count,
    count(distinct category_code) as unique_categories
from {{ ref("protocols") }}
where is_current = true
group by protocol_type
order by protocol_count desc;
```

#### Validation 3: Alias Completeness
```sql
-- Check for protocols without aliases
select
    protocol_id,
    protocol_name,
    aliases,
    array_size(aliases) as alias_count
from {{ ref("protocols") }}
where is_current = true
    and (aliases is null or array_size(aliases) = 0)
order by protocol_name;
-- Expected: 0 (all protocols should have at least one alias)
```

**Deliverables:**
- [ ] Validation SQL scripts
- [ ] Data quality report with findings

---

## Phase 6: Documentation & Migration

### Task 6.1: Update Documentation

**Objective:** Document new protocol dimensions architecture

**Documents to Create/Update:**

1. **Architecture Documentation**
   - File: `documentation/architecture/PROTOCOL_DIMENSIONS_ARCHITECTURE.md`
   - Content: Three-table design, relationships, use cases

2. **Usage Guide**
   - File: `documentation/guides/PROTOCOL_DIMENSIONS_USAGE_GUIDE.md`
   - Content: Query patterns, examples, best practices

3. **Migration Guide**
   - File: `documentation/guides/APPLICATIONS_TO_PROTOCOLS_MIGRATION_GUIDE.md`
   - Content: For downstream consumers, column mappings, breaking changes

4. **Stablecoin Integration Guide**
   - File: `documentation/guides/STABLECOIN_PROTOCOL_INTEGRATION.md`
   - Content: How to use protocol dimensions for stablecoin tracking

**Deliverables:**
- [ ] Architecture documentation
- [ ] Usage guide with query examples
- [ ] Migration guide for downstream consumers
- [ ] Stablecoin integration guide

---

### Task 6.2: Create Compatibility Views

**Objective:** Provide backward compatibility for legacy consumers

**Views to Create:**

#### Legacy Application View
```sql
-- models/compatibility/dim_applications_compat.sql
{{ config(
    alias="dim_applications_compat",
    materialized="view",
    database="GOLD",
    schema="DIMENSIONS"
) }}

-- Backward compatibility view for legacy dim_applications consumers
select
    protocol_id as application_id,
    protocol_sk as application_sk,
    legacy_artemis_application_id,
    protocol_name as app_name,
    category_code,
    sub_category_code,
    coingecko_id,
    ecosystem_id,
    defillama_protocol_id,
    is_visible,
    token_symbol,
    icon_url,
    description,
    website_url,
    github_url,
    x_handle,
    discord_handle,
    developer_org,
    developer_contact_email,
    developer_contact_x,
    last_updated_by,
    effective_start_ts,
    effective_end_ts,
    is_current,
    ingested_at
from {{ ref("protocols") }}
```

#### Legacy Stablecoin Contracts View
```sql
-- models/compatibility/fact_{chain}_stablecoin_contracts_compat.sql
-- Create per-chain views for legacy compatibility

{{ config(
    alias="fact_ethereum_stablecoin_contracts_compat",
    materialized="view"
) }}

select
    pc.token_symbol as symbol,
    pc.contract_address,
    pc.decimals as num_decimals,
    p.coingecko_id,
    0 as initial_supply  -- No longer tracked in new model
from {{ ref("protocol_contracts") }} pc
join {{ ref("protocols") }} p
    on pc.protocol_id = p.protocol_id
    and p.category_code = 'stablecoin'
    and p.is_current = true
join {{ ref("chains") }} c
    on pc.artemis_chain_id = c.artemis_chain_id
    and c.chain = 'ethereum'
    and c.is_current = true
where pc.is_current = true
    and pc.contract_type = 'token'
```

**Deliverables:**
- [ ] Compatibility views for dim_applications
- [ ] Compatibility views for legacy stablecoin contracts
- [ ] Documentation of compatibility layer

---

### Task 6.3: Update Downstream Dependencies

**Objective:** Identify and update all references to dim_applications

**Steps:**

1. **Find All References**
```bash
# Search for dim_applications usage
grep -r "dim_applications" nextgen_dbt/models/
grep -r "application_id" nextgen_dbt/models/ | grep -v "protocol"

# Check legacy project
grep -r "dim_all_apps_gold" dbt/models/
```

2. **Update Known Consumers**
   - Stablecoin models (to use new protocol dimensions)
   - Address labeling models (if any)
   - Reporting models

3. **Create Migration Checklist**
   - Document each consumer
   - Provide migration instructions
   - Set deprecation timeline

**Deliverables:**
- [ ] List of all downstream consumers
- [ ] Migration plan for each consumer
- [ ] Updated references to use protocols

---

## Phase 7: Deployment & Rollout

### Task 7.1: Staging Deployment

**Objective:** Deploy to staging environment for testing

**Steps:**

1. **Deploy Dimension Tables**
```bash
# Seed protocols
dbt seed --select protocols_seed protocol_contracts_seed protocol_special_addresses_seed

# Build dimensions
dbt run --select protocols+ protocol_contracts+ protocol_special_addresses+

# Run tests
dbt test --select protocols+ protocol_contracts+ protocol_special_addresses+
```

2. **Validate Data**
   - Run all validation queries (Task 5.3)
   - Check row counts vs legacy
   - Verify relationships

3. **Test Downstream Integration**
   - Run stablecoin models using new dimensions
   - Verify output matches legacy

**Deliverables:**
- [ ] Staging deployment complete
- [ ] Validation report
- [ ] Test results

---

### Task 7.2: Production Deployment

**Objective:** Deploy to production

**Deployment Plan:**

1. **Pre-Deployment**
   - Announce deprecation of dim_applications
   - Provide 30-day migration window
   - Deploy compatibility views

2. **Deployment**
   - Deploy during low-traffic window
   - Run full refresh of all three dimensions
   - Enable incremental processing

3. **Post-Deployment**
   - Monitor pipeline performance
   - Verify downstream consumers
   - Address any issues

**Rollback Plan:**
- Compatibility views allow instant rollback
- Original dim_applications preserved for 90 days
- Git revert available

**Deliverables:**
- [ ] Production deployment complete
- [ ] Monitoring dashboards updated
- [ ] Incident response plan documented

---

### Task 7.3: Deprecation & Cleanup

**Objective:** Deprecate legacy dim_applications after migration period

**Timeline:**
- **Day 0**: Production deployment
- **Day 30**: Review downstream migration status
- **Day 60**: Final migration deadline, deprecation warnings
- **Day 90**: Remove dim_applications, compatibility views optional

**Cleanup Tasks:**
- [ ] Archive dim_applications models
- [ ] Remove legacy stablecoin contract models
- [ ] Update documentation to remove legacy references
- [ ] Clean up unused seeds

---

## Success Criteria

### Functional Requirements
- ✅ All three protocol dimensions build successfully
- ✅ Stablecoin contracts and special addresses migrated from legacy
- ✅ Protocol aliases enable fuzzy matching
- ✅ SCD Type 2 history preserved for all dimensions
- ✅ Backward compatibility maintained via views

### Data Quality Requirements
- ✅ 100% of legacy stablecoin contracts present in protocol_contracts
- ✅ 100% of protocols have at least one alias
- ✅ All foreign key relationships valid
- ✅ No duplicate protocol_id or contract_id values

### Performance Requirements
- ✅ Full refresh completes in < 30 minutes
- ✅ Incremental builds complete in < 5 minutes
- ✅ Query performance matches or exceeds legacy

---

## Risk Assessment

### High Risk
1. **Breaking changes for downstream consumers**
   - Mitigation: Compatibility views, 90-day migration period, clear documentation

2. **Data loss during migration**
   - Mitigation: Preserve legacy models, incremental migration, thorough testing

### Medium Risk
3. **Performance degradation**
   - Mitigation: Clustering on frequently queried columns, incremental strategy optimization

4. **Incomplete contract extraction**
   - Mitigation: Automated extraction scripts, validation queries, manual review

### Low Risk
5. **Schema drift between environments**
   - Mitigation: Version-controlled seeds, CI/CD testing, schema tests

---

## Timeline Estimate

| Phase | Duration | Dependencies |
|-------|----------|--------------|
| Phase 1: Schema Design | 3-5 days | None |
| Phase 2: Data Migration | 5-7 days | Phase 1 |
| Phase 3: Directory Setup | 1-2 days | Phase 2 |
| Phase 4: Schema Implementation | 10-15 days | Phase 3 |
| Phase 5: Testing | 5-7 days | Phase 4 |
| Phase 6: Documentation | 3-5 days | Phase 5 |
| Phase 7: Deployment | 5-7 days | Phase 6 |
| **Total** | **32-48 days** | ~6-9 weeks |

---

## Next Steps

1. **Review this plan** with stakeholders
2. **Approve schema designs** for all three dimensions
3. **Begin Phase 1**: Finalize schemas and get sign-off
4. **Kick off Phase 2**: Start data extraction scripts

---

**Plan Version:** 1.0
**Last Updated:** 2026-01-05
**Status:** Draft - Pending Review
