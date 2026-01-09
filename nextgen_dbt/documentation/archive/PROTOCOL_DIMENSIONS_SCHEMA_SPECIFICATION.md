# Protocol Dimensions Schema Specification

**Version:** 1.0
**Date:** 2026-01-05
**Status:** Draft - Ready for Review
**Purpose:** Definitive schema specification for the three protocol dimension tables

---

## Table of Contents

1. [Overview](#overview)
2. [dim_protocols Schema](#dim_protocols-schema)
3. [dim_protocol_contracts Schema](#dim_protocol_contracts-schema)
4. [dim_protocol_special_addresses Schema](#dim_protocol_special_addresses-schema)
5. [Relationships & Foreign Keys](#relationships--foreign-keys)
6. [Enumerations & Taxonomies](#enumerations--taxonomies)
7. [Implementation Notes](#implementation-notes)

---

## Overview

### Three-Table Architecture

```
dim_protocols (PARENT)
├─ protocol_id (PK)
├─ protocol_type, protocol_name, aliases
└─ SCD Type 2 fields

dim_protocol_contracts (CHILD)
├─ contract_id (PK: chain:address)
├─ protocol_id (FK → dim_protocols)
├─ artemis_chain_id (FK → dim_chains)
└─ Contract-specific fields

dim_protocol_special_addresses (CHILD)
├─ special_address_id (PK: chain:protocol:address)
├─ protocol_id (FK → dim_protocols)
├─ artemis_chain_id (FK → dim_chains)
└─ Relationship-specific fields
```

### Key Design Principles

1. **Hierarchical Parent-Child**: Protocols are the parent entity, contracts and special addresses are children
2. **Chain-Agnostic Protocols**: Protocol metadata is chain-independent (e.g., "Circle" protocol exists once)
3. **Chain-Specific Contracts**: Contracts are deployed per-chain (e.g., USDC on Ethereum vs USDC on Polygon)
4. **SCD Type 2 for All**: Full historical tracking with effective_start_ts, effective_end_ts, is_current
5. **Data Lineage**: All tables track source_system, source_identifier, first_observed_run_id
6. **Flexible Metadata**: JSON fields for protocol-specific attributes (metadata_json)

---

## dim_protocols Schema

### Purpose
Chain-agnostic protocol metadata registry. One record per protocol per version.

### Primary Key
- `protocol_id` + `effective_start_ts` (unique combination for SCD Type 2)

### Complete Field Specification

| Field Name | Data Type | Nullable | Description | Source | Example |
|------------|-----------|----------|-------------|--------|---------|
| **Identity Fields** |
| `change_id` | VARCHAR | NOT NULL | Unique change identifier (MD5 hash) | Generated | `abc123...` |
| `protocol_sk` | VARCHAR | NOT NULL | Surrogate key (dbt_utils.generate_surrogate_key) | Generated | `def456...` |
| `protocol_id` | VARCHAR | NOT NULL | Business key, unique protocol identifier | Seed/Manual | `circle`, `uniswap`, `makerdao` |
| **Naming & Identity** |
| `protocol_name` | VARCHAR | NOT NULL | Display name of protocol | Seed/Manual | `Circle`, `Uniswap V3`, `MakerDAO` |
| `protocol_name_clean` | VARCHAR | NOT NULL | Normalized name (lowercase, no special chars) | Generated | `circle`, `uniswap_v3`, `makerdao` |
| `aliases` | VARIANT | NOT NULL | JSON array of alternative names | Generated | `["USDC", "Circle", "USD Coin"]` |
| **Classification** |
| `protocol_type` | VARCHAR | NOT NULL | High-level protocol classification | Inferred | `token`, `defi_app`, `bridge`, `dao` |
| `category_code` | VARCHAR | NULL | Detailed category (legacy field) | Seed | `stablecoin`, `dex`, `lending` |
| `sub_category_code` | VARCHAR | NULL | Sub-category (legacy field) | Seed | `fiat_backed_stablecoin`, `amm` |
| **External Identifiers** |
| `legacy_artemis_application_id` | VARCHAR | NULL | FK to legacy dim_all_apps_gold | Seed | `circle`, `uniswap-v3` |
| `coingecko_id` | VARCHAR | NULL | CoinGecko API identifier | Seed | `usd-coin`, `uniswap` |
| `ecosystem_id` | NUMBER | NULL | Internal ecosystem identifier | Seed | `1`, `2`, `3` |
| `defillama_protocol_id` | NUMBER | NULL | DefiLlama protocol ID | Seed | `123`, `456` |
| **Display & Metadata** |
| `is_visible` | BOOLEAN | NOT NULL | Whether protocol is visible in UI | Seed | `true`, `false` |
| `token_symbol` | VARCHAR | NULL | Primary token symbol (if applicable) | Seed | `USDC`, `UNI`, `DAI` |
| `icon_url` | VARCHAR | NULL | Protocol logo/icon URL | Seed | `https://...` |
| `description` | VARCHAR | NULL | Protocol description | Seed | `USD Coin is a fully...` |
| `website_url` | VARCHAR | NULL | Official website | Seed | `https://www.circle.com` |
| `github_url` | VARCHAR | NULL | GitHub repository | Seed | `https://github.com/...` |
| `x_handle` | VARCHAR | NULL | Twitter/X handle | Seed | `@circle` |
| `discord_handle` | VARCHAR | NULL | Discord server URL | Seed | `https://discord.gg/...` |
| **Developer Contact** |
| `developer_org` | VARCHAR | NULL | Developer organization name | Seed | `Circle Internet Financial` |
| `developer_contact_email` | VARCHAR | NULL | Developer contact email | Seed | `support@circle.com` |
| `developer_contact_x` | VARCHAR | NULL | Developer Twitter/X handle | Seed | `@circledevs` |
| `last_updated_by` | VARCHAR | NULL | Who last updated this record | Manual | `chris@example.com` |
| **Data Lineage (NEW from Foxxed)** |
| `source_system` | VARCHAR | NOT NULL | Origin system for this record | System | `seed`, `manual`, `foxxed`, `automated_discovery` |
| `source_identifier` | VARCHAR | NULL | Original ID in source system | System | `circle`, `123` |
| `first_observed_run_id` | VARCHAR | NULL | Pipeline run ID when first added | System | `run_20260105_123456` |
| `first_observed_date` | DATE | NULL | Date first added to system | System | `2026-01-05` |
| **Flexible Metadata (NEW from Foxxed)** |
| `metadata_json` | VARIANT | NULL | Protocol-specific metadata (JSON) | Various | `{"market_cap": 10000000, ...}` |
| **SCD Type 2 Fields** |
| `effective_start_ts` | TIMESTAMP_NTZ | NOT NULL | When this version became effective | System | `2026-01-05 10:00:00` |
| `effective_end_ts` | TIMESTAMP_NTZ | NOT NULL | When this version expired | System | `9999-12-31 00:00:00` |
| `is_current` | BOOLEAN | NOT NULL | Whether this is the current version | System | `true`, `false` |
| **Audit Fields** |
| `source_rank` | INTEGER | NOT NULL | Precedence (1=manual, 2=seed) | System | `1`, `2` |
| `ingested_at` | TIMESTAMP_NTZ | NOT NULL | When record was ingested | System | `2026-01-05 10:00:00` |
| `attribute_hash` | VARCHAR | NOT NULL | MD5 hash of mutable fields | Generated | `abc123...` |

### Constraints & Validation

```sql
-- Primary Key
PRIMARY KEY (change_id)

-- Unique Constraints
UNIQUE (protocol_id, effective_start_ts)

-- Not Null Constraints
CHECK (protocol_id IS NOT NULL)
CHECK (protocol_name IS NOT NULL)
CHECK (protocol_name_clean IS NOT NULL)
CHECK (aliases IS NOT NULL)
CHECK (protocol_type IS NOT NULL)
CHECK (is_visible IS NOT NULL)
CHECK (source_system IS NOT NULL)

-- Enum Constraints
CHECK (protocol_type IN (
    'token', 'defi_app', 'bridge', 'dao',
    'nft_collection', 'infrastructure', 'cefi',
    'gaming', 'social'
))

CHECK (source_system IN (
    'seed', 'manual', 'foxxed', 'automated_discovery', 'legacy_migration'
))

-- JSON Validation
CHECK (is_array(aliases) AND array_size(aliases) > 0)
```

### Sample Record

```sql
{
  "change_id": "abc123def456...",
  "protocol_sk": "xyz789ghi012...",
  "protocol_id": "circle",
  "protocol_name": "Circle",
  "protocol_name_clean": "circle",
  "aliases": ["USDC", "Circle", "USD Coin", "usdc"],
  "protocol_type": "token",
  "category_code": "stablecoin",
  "sub_category_code": "fiat_backed_stablecoin",
  "legacy_artemis_application_id": "circle",
  "coingecko_id": "usd-coin",
  "ecosystem_id": 1,
  "defillama_protocol_id": 123,
  "is_visible": true,
  "token_symbol": "USDC",
  "icon_url": "https://example.com/usdc.png",
  "description": "USD Coin is a fully-backed stablecoin issued by Circle.",
  "website_url": "https://www.circle.com",
  "github_url": "https://github.com/circlefin",
  "x_handle": "@circle",
  "discord_handle": "https://discord.gg/circle",
  "developer_org": "Circle Internet Financial",
  "developer_contact_email": "support@circle.com",
  "developer_contact_x": "@circledevs",
  "last_updated_by": "chris@example.com",
  "source_system": "seed",
  "source_identifier": "circle",
  "first_observed_run_id": "run_20260105_123456",
  "first_observed_date": "2026-01-05",
  "metadata_json": {
    "market_cap_usd": 50000000000,
    "circulating_supply": 50000000000,
    "regulatory_status": "regulated",
    "issuer_country": "US"
  },
  "effective_start_ts": "2026-01-05 10:00:00",
  "effective_end_ts": "9999-12-31 00:00:00",
  "is_current": true,
  "source_rank": 2,
  "ingested_at": "2026-01-05 10:00:00",
  "attribute_hash": "abc123..."
}
```

---

## dim_protocol_contracts Schema

### Purpose
Chain-specific protocol contract deployments. Tracks contracts deployed by protocols on various chains.

### Primary Key
- `change_id` (unique per version for SCD Type 2)
- Business key: `contract_id` = `artemis_chain_id:contract_address`

### Complete Field Specification

| Field Name | Data Type | Nullable | Description | Source | Example |
|------------|-----------|----------|-------------|--------|---------|
| **Identity Fields** |
| `change_id` | VARCHAR | NOT NULL | Unique change identifier (MD5 hash) | Generated | `abc123...` |
| `contract_id` | VARCHAR | NOT NULL | Composite PK: `artemis_chain_id:contract_address` | Generated | `{hash}:0xabc...` |
| **Foreign Keys** |
| `protocol_id` | VARCHAR | NOT NULL | FK to dim_protocols.protocol_id (renamed from `protocol` in BRONZE) | Seed | `circle`, `uniswap` |
| `artemis_chain_id` | VARCHAR | NOT NULL | FK to dim_chains.artemis_chain_id (JOINed from dim_chains) | Generated | `{hash}` |
| **Natural Keys (for querying)** |
| `chain` | VARCHAR | NOT NULL | Human-readable chain name | Seed | `ethereum`, `polygon` |
| `vm_type` | VARCHAR | NOT NULL | Virtual machine type | Seed | `evm`, `move`, `svm` |
| **Contract Identification** |
| `contract_address` | VARCHAR | NOT NULL | Deployed contract address (lowercase) | Seed | `0xa0b86991c6218b36c1d19d4a2e9eb0ce3606eb48` |
| `contract_type` | VARCHAR | NOT NULL | Contract type classification | Seed | `token`, `router`, `pool`, `factory` |
| `contract_subtype` | VARCHAR | NULL | Contract subtype (more specific) | Seed | `erc20`, `v2_router`, `v3_pool` |
| **Token-Specific Fields** |
| `token_symbol` | VARCHAR | NULL | Token symbol (for token contracts) | Seed | `USDC`, `WETH` |
| `token_name` | VARCHAR | NULL | Full token name | Seed | `USD Coin`, `Wrapped Ether` |
| `decimals` | NUMBER | NULL | Token decimals | Seed | `6`, `18` |
| **Deployment Information** |
| `deployment_block` | NUMBER | NULL | Block number where deployed | Manual | `12345678` |
| `deployment_date` | DATE | NULL | Date deployed | Manual | `2021-05-01` |
| `deployment_tx_hash` | VARCHAR | NULL | Deployment transaction hash | Manual | `0xdef456...` |
| `deployer_address` | VARCHAR | NULL | Address that deployed contract (lowercase) | Manual | `0x123abc...` |
| **Contract Metadata** |
| `description` | VARCHAR | NULL | Contract description | Manual | `USDC token contract on Ethereum` |
| `is_proxy` | BOOLEAN | NULL | Whether contract is a proxy | Manual | `true`, `false` |
| `implementation_address` | VARCHAR | NULL | Implementation address if proxy (lowercase) | Manual | `0x789def...` |
| **Status Fields** |
| `is_active` | BOOLEAN | NOT NULL | Whether contract is currently active | Seed | `true`, `false` |
| `deprecated_date` | DATE | NULL | Date contract was deprecated | Manual | `2024-01-15` |
| `replacement_contract_id` | VARCHAR | NULL | FK to replacement contract | Manual | `eip155:1:0xnew...` |
| **Data Lineage** |
| `source_system` | VARCHAR | NOT NULL | Origin system for this record | System | `seed`, `manual`, `legacy_migration` |
| `source_identifier` | VARCHAR | NULL | Original ID in source system | System | `ethereum_usdc`, `123` |
| `first_observed_run_id` | VARCHAR | NULL | Pipeline run ID when first added | System | `run_20260105_123456` |
| **SCD Type 2 Fields** |
| `effective_start_ts` | TIMESTAMP_NTZ | NOT NULL | When this version became effective | System | `2026-01-05 10:00:00` |
| `effective_end_ts` | TIMESTAMP_NTZ | NOT NULL | When this version expired | System | `9999-12-31 00:00:00` |
| `is_current` | BOOLEAN | NOT NULL | Whether this is the current version | System | `true`, `false` |
| **Audit Fields** |
| `ingested_at` | TIMESTAMP_NTZ | NOT NULL | When record was ingested | System | `2026-01-05 10:00:00` |
| `updated_at` | TIMESTAMP_NTZ | NOT NULL | When record was last updated | System | `2026-01-05 10:00:00` |
| `attribute_hash` | VARCHAR | NOT NULL | MD5 hash of mutable fields | Generated | `abc123...` |

### Constraints & Validation

```sql
-- Primary Key
PRIMARY KEY (change_id)

-- Unique Constraints
UNIQUE (contract_id, effective_start_ts)

-- Foreign Keys
FOREIGN KEY (protocol_id) REFERENCES dim_protocols(protocol_id)
FOREIGN KEY (artemis_chain_id) REFERENCES dim_chains(artemis_chain_id)

-- Not Null Constraints
CHECK (contract_id IS NOT NULL)
CHECK (protocol_id IS NOT NULL)
CHECK (artemis_chain_id IS NOT NULL)
CHECK (contract_address IS NOT NULL)
CHECK (contract_type IS NOT NULL)
CHECK (is_active IS NOT NULL)
CHECK (source_system IS NOT NULL)

-- Enum Constraints
CHECK (contract_type IN (
    'token', 'router', 'pool', 'factory', 'vault',
    'lending_pool', 'staking', 'nft', 'governance', 'bridge'
))

CHECK (contract_subtype IN (
    'erc20', 'erc721', 'erc1155', 'erc4626',
    'v2_router', 'v3_router', 'v2_pool', 'v3_pool',
    'lending_pool', 'vault', 'staking_contract',
    'factory', 'governor', 'timelock', 'multisig',
    'canonical_bridge', 'oft_adapter', NULL
))

-- Address Validation
CHECK (contract_address = lower(contract_address))
CHECK (deployer_address IS NULL OR deployer_address = lower(deployer_address))
CHECK (implementation_address IS NULL OR implementation_address = lower(implementation_address))

-- contract_id Format Validation
CHECK (contract_id = concat(artemis_chain_id, ':', contract_address))

-- Token Field Validation
CHECK (
    (contract_type = 'token' AND token_symbol IS NOT NULL AND decimals IS NOT NULL)
    OR (contract_type != 'token')
)
```

### Sample Record

```sql
{
  "change_id": "def789abc123...",
  "contract_id": "{surrogate_key_hash}:0xa0b86991c6218b36c1d19d4a2e9eb0ce3606eb48",
  "protocol_id": "circle",
  "artemis_chain_id": "{surrogate_key_hash}",
  "chain": "ethereum",
  "vm_type": "evm",
  "contract_address": "0xa0b86991c6218b36c1d19d4a2e9eb0ce3606eb48",
  "contract_type": "token",
  "contract_subtype": "erc20",
  "token_symbol": "USDC",
  "token_name": "USD Coin",
  "decimals": 6,
  "deployment_block": 6082465,
  "deployment_date": "2018-08-08",
  "deployment_tx_hash": "0x80251eb6fdb48ae7d6f90a56a3aa1c46fd6175cd1e0fa0d45ad1b8e4b0ab084b",
  "deployer_address": "0x95ba4cf87d6723ad9c0db21737d862be80e93911",
  "description": "USDC stablecoin token contract on Ethereum mainnet",
  "is_proxy": true,
  "implementation_address": "0xa2327a938febf5fec13bacfb16ae10ecbc4cbdcf",
  "is_active": true,
  "deprecated_date": null,
  "replacement_contract_id": null,
  "source_system": "legacy_migration",
  "source_identifier": "ethereum_usdc",
  "first_observed_run_id": "run_20260105_123456",
  "effective_start_ts": "2026-01-05 10:00:00",
  "effective_end_ts": "9999-12-31 00:00:00",
  "is_current": true,
  "ingested_at": "2026-01-05 10:00:00",
  "updated_at": "2026-01-05 10:00:00",
  "attribute_hash": "def789..."
}
```

---

## dim_protocol_special_addresses Schema

### Purpose
Special addresses related to protocols (treasuries, bridges, fee collectors, multisigs, etc.).

### Primary Key
- `change_id` (unique per version for SCD Type 2)
- Business key: `special_address_id` = `artemis_chain_id:protocol_id:special_address`

### Complete Field Specification

| Field Name | Data Type | Nullable | Description | Source | Example |
|------------|-----------|----------|-------------|--------|---------|
| **Identity Fields** |
| `change_id` | VARCHAR | NOT NULL | Unique change identifier (MD5 hash) | Generated | `abc123...` |
| `special_address_id` | VARCHAR | NOT NULL | Composite PK: `chain:protocol:address` | Generated | `eip155:1:circle:0xabc...` |
| **Foreign Keys** |
| `protocol_id` | VARCHAR | NOT NULL | FK to dim_protocols.protocol_id | Seed/Manual | `circle`, `tether` |
| `artemis_chain_id` | VARCHAR | NOT NULL | FK to dim_chains.artemis_chain_id | Seed | `eip155:1`, `eip155:137` |
| `primary_contract_address` | VARCHAR | NULL | FK to dim_protocol_contracts (optional) | Seed | `0xa0b86991c...` |
| **Address Identification** |
| `special_address` | VARCHAR | NOT NULL | The special address (lowercase) | Seed | `0x5754284f345afc66a98fbb0a0afe71e0f007b949` |
| `relationship_type` | VARCHAR | NOT NULL | Type of relationship to protocol | Seed | `treasury`, `bridge`, `fee_collector` |
| `relationship_subtype` | VARCHAR | NULL | More specific relationship classification | Seed | `canonical_bridge`, `pegkeeper` |
| **Bridge-Specific Fields** |
| `destination_chain_id` | VARCHAR | NULL | FK to dim_chains (for bridges) | Seed | `eip155:137`, `eip155:42161` |
| `bridge_direction` | VARCHAR | NULL | Direction of bridge | Seed | `inbound`, `outbound`, `bidirectional` |
| **Metadata** |
| `description` | VARCHAR | NULL | Description of special address | Manual | `USDC treasury address on Ethereum` |
| `address_label` | VARCHAR | NULL | Short label for address | Manual | `USDC Treasury`, `Wormhole Bridge` |
| **Status Fields** |
| `is_active` | BOOLEAN | NOT NULL | Whether address is currently active | Seed | `true`, `false` |
| `deprecated_date` | DATE | NULL | Date address was deprecated | Manual | `2024-01-15` |
| **Data Lineage** |
| `source_system` | VARCHAR | NOT NULL | Origin system for this record | System | `seed`, `manual`, `legacy_migration` |
| `source_identifier` | VARCHAR | NULL | Original ID in source system | System | `usdc_treasury_eth`, `123` |
| `first_observed_run_id` | VARCHAR | NULL | Pipeline run ID when first added | System | `run_20260105_123456` |
| **SCD Type 2 Fields** |
| `effective_start_ts` | TIMESTAMP_NTZ | NOT NULL | When this version became effective | System | `2026-01-05 10:00:00` |
| `effective_end_ts` | TIMESTAMP_NTZ | NOT NULL | When this version expired | System | `9999-12-31 00:00:00` |
| `is_current` | BOOLEAN | NOT NULL | Whether this is the current version | System | `true`, `false` |
| **Audit Fields** |
| `ingested_at` | TIMESTAMP_NTZ | NOT NULL | When record was ingested | System | `2026-01-05 10:00:00` |
| `updated_at` | TIMESTAMP_NTZ | NOT NULL | When record was last updated | System | `2026-01-05 10:00:00` |
| `attribute_hash` | VARCHAR | NOT NULL | MD5 hash of mutable fields | Generated | `abc123...` |

### Constraints & Validation

```sql
-- Primary Key
PRIMARY KEY (change_id)

-- Unique Constraints
UNIQUE (special_address_id, effective_start_ts)

-- Foreign Keys
FOREIGN KEY (protocol_id) REFERENCES dim_protocols(protocol_id)
FOREIGN KEY (artemis_chain_id) REFERENCES dim_chains(artemis_chain_id)
FOREIGN KEY (destination_chain_id) REFERENCES dim_chains(artemis_chain_id)

-- Not Null Constraints
CHECK (special_address_id IS NOT NULL)
CHECK (protocol_id IS NOT NULL)
CHECK (artemis_chain_id IS NOT NULL)
CHECK (special_address IS NOT NULL)
CHECK (relationship_type IS NOT NULL)
CHECK (is_active IS NOT NULL)
CHECK (source_system IS NOT NULL)

-- Enum Constraints
CHECK (relationship_type IN (
    'treasury', 'bridge', 'fee_collector', 'multisig',
    'reserve', 'controller', 'pegkeeper', 'oft',
    'deployer', 'admin', 'minter', 'burner'
))

CHECK (relationship_subtype IN (
    'canonical_bridge', 'wormhole', 'layerzero_oft',
    'circle_cctm', 'stargate', 'across', 'relay',
    'pegkeeper', 'primary_reserve', 'secondary_reserve',
    'fee_recipient', 'protocol_owned_liquidity',
    'governance_multisig', 'treasury_multisig',
    'emergency_multisig', NULL
))

CHECK (bridge_direction IN ('inbound', 'outbound', 'bidirectional', NULL))

-- Address Validation
CHECK (special_address = lower(special_address))
CHECK (primary_contract_address IS NULL OR primary_contract_address = lower(primary_contract_address))

-- special_address_id Format Validation
CHECK (special_address_id = concat(artemis_chain_id, ':', protocol_id, ':', special_address))

-- Bridge Field Validation
CHECK (
    (relationship_type = 'bridge' AND destination_chain_id IS NOT NULL)
    OR (relationship_type != 'bridge')
)
```

### Sample Record

```sql
{
  "change_id": "ghi456def789...",
  "special_address_id": "eip155:1:circle:0x5754284f345afc66a98fbb0a0afe71e0f007b949",
  "protocol_id": "circle",
  "artemis_chain_id": "eip155:1",
  "primary_contract_address": "0xa0b86991c6218b36c1d19d4a2e9eb0ce3606eb48",
  "special_address": "0x5754284f345afc66a98fbb0a0afe71e0f007b949",
  "relationship_type": "treasury",
  "relationship_subtype": "primary_reserve",
  "destination_chain_id": null,
  "bridge_direction": null,
  "description": "USDC treasury/reserve address holding USD reserves backing USDC on Ethereum",
  "address_label": "USDC Treasury",
  "is_active": true,
  "deprecated_date": null,
  "source_system": "legacy_migration",
  "source_identifier": "usdc_treasury_ethereum",
  "first_observed_run_id": "run_20260105_123456",
  "effective_start_ts": "2026-01-05 10:00:00",
  "effective_end_ts": "9999-12-31 00:00:00",
  "is_current": true,
  "ingested_at": "2026-01-05 10:00:00",
  "updated_at": "2026-01-05 10:00:00",
  "attribute_hash": "ghi456..."
}
```

---

## Relationships & Foreign Keys

### Entity Relationship Diagram

```
┌─────────────────────┐
│   dim_protocols     │ (PARENT)
│  protocol_id (PK)   │
└──────────┬──────────┘
           │
           │ 1:N
           │
    ┌──────┴───────────────────────────────────┐
    │                                          │
    │                                          │
    ▼                                          ▼
┌─────────────────────────┐        ┌──────────────────────────────┐
│ dim_protocol_contracts  │        │ dim_protocol_special_addresses │
│ contract_id (PK)        │        │ special_address_id (PK)        │
│ protocol_id (FK)        │        │ protocol_id (FK)               │
│ artemis_chain_id (FK)   │        │ artemis_chain_id (FK)          │
└─────────────────────────┘        │ primary_contract_address (FK)  │
                                   └──────────────────────────────┘
           │                                          │
           │                                          │
           └──────────────────┬───────────────────────┘
                              │
                              │ N:1
                              ▼
                    ┌──────────────────┐
                    │   dim_chains     │
                    │ artemis_chain_id │
                    │      (PK)        │
                    └──────────────────┘
```

### Foreign Key Definitions

```sql
-- dim_protocol_contracts
ALTER TABLE dim_protocol_contracts
ADD CONSTRAINT fk_contracts_protocol
    FOREIGN KEY (protocol_id)
    REFERENCES dim_protocols(protocol_id);

ALTER TABLE dim_protocol_contracts
ADD CONSTRAINT fk_contracts_chain
    FOREIGN KEY (artemis_chain_id)
    REFERENCES dim_chains(artemis_chain_id);

-- dim_protocol_special_addresses
ALTER TABLE dim_protocol_special_addresses
ADD CONSTRAINT fk_special_protocol
    FOREIGN KEY (protocol_id)
    REFERENCES dim_protocols(protocol_id);

ALTER TABLE dim_protocol_special_addresses
ADD CONSTRAINT fk_special_chain
    FOREIGN KEY (artemis_chain_id)
    REFERENCES dim_chains(artemis_chain_id);

ALTER TABLE dim_protocol_special_addresses
ADD CONSTRAINT fk_special_dest_chain
    FOREIGN KEY (destination_chain_id)
    REFERENCES dim_chains(artemis_chain_id);

-- Optional: Link special addresses to contracts
-- Note: Not enforced as FK to allow flexibility
-- (special address may not have a primary contract)
```

---

## Enumerations & Taxonomies

### Protocol Type Taxonomy

| Value | Description | Examples | Use Cases |
|-------|-------------|----------|-----------|
| `token` | Token protocols (stablecoins, governance, wrapped) | USDC, UNI, WETH, DAI | Stablecoin tracking, token analytics |
| `defi_app` | DeFi applications with smart contracts | Uniswap, Aave, Compound, Curve | DEX metrics, lending analytics |
| `bridge` | Cross-chain bridge protocols | Wormhole, Stargate, Across, Relay | Bridge volume tracking |
| `dao` | Decentralized autonomous organizations | MakerDAO, Uniswap DAO | Governance analytics |
| `nft_collection` | NFT collections | CryptoPunks, BAYC, Pudgy Penguins | NFT marketplace analytics |
| `infrastructure` | Chain infrastructure (oracles, indexers) | Chainlink, The Graph, QuickNode | Infrastructure monitoring |
| `cefi` | Centralized finance services | Binance, Crypto.com, Coinbase | CEX integration |
| `gaming` | Gaming/metaverse applications | Axie Infinity, Decentraland | Gaming metrics |
| `social` | Social/communication platforms | Lens Protocol, Farcaster | Social analytics |

### Contract Type Taxonomy

| Value | Description | Contract Subtypes | Examples |
|-------|-------------|-------------------|----------|
| `token` | Token contracts | `erc20`, `erc721`, `erc1155`, `erc4626` | USDC, WETH, CryptoPunks |
| `router` | DEX router contracts | `v2_router`, `v3_router`, `universal_router` | Uniswap Router, SushiSwap Router |
| `pool` | Liquidity pool contracts | `v2_pool`, `v3_pool`, `stable_pool` | Uniswap V3 Pool, Curve Pool |
| `factory` | Factory contracts | `v2_factory`, `v3_factory` | Uniswap Factory |
| `vault` | Vault contracts | `yield_vault`, `strategy_vault` | Yearn Vault, Aave Vault |
| `lending_pool` | Lending pool contracts | `lending_pool`, `ctoken` | Aave Pool, Compound cToken |
| `staking` | Staking contracts | `staking_pool`, `rewards_distributor` | Lido stETH, Uniswap Staking |
| `nft` | NFT collection contracts | `erc721`, `erc1155` | CryptoPunks, BAYC |
| `governance` | Governance contracts | `governor`, `timelock` | Governor Bravo, Timelock |
| `bridge` | Bridge contracts | `canonical_bridge`, `oft_adapter` | Wormhole, LayerZero OFT |

### Relationship Type Taxonomy

| Value | Description | Subtypes | Examples |
|-------|-------------|----------|----------|
| `treasury` | Protocol treasury/reserve | `primary_reserve`, `secondary_reserve` | USDC Treasury, MakerDAO PSM |
| `bridge` | Cross-chain bridge | `canonical_bridge`, `wormhole`, `layerzero_oft`, `circle_cctm`, `stargate`, `across`, `relay` | USDC Wormhole, USDT LayerZero |
| `fee_collector` | Fee collection address | `fee_recipient`, `protocol_owned_liquidity` | Uniswap Fee Collector |
| `multisig` | Governance multisig | `governance_multisig`, `treasury_multisig`, `emergency_multisig` | Circle Multisig |
| `reserve` | Reserve/backing address | `primary_reserve`, `secondary_reserve` | USDC Reserve |
| `controller` | Controller contract | - | MakerDAO Controller |
| `pegkeeper` | Peg stability mechanism | `pegkeeper` | Curve crvUSD Pegkeeper |
| `oft` | Omnichain Fungible Token | `layerzero_oft` | USDT OFT |
| `deployer` | Contract deployer | - | Circle Deployer |
| `admin` | Admin/owner address | - | Contract Admin |
| `minter` | Token minter address | - | USDC Minter |
| `burner` | Token burner address | - | USDC Burner |

### Source System Taxonomy

| Value | Description | Used In |
|-------|-------------|---------|
| `seed` | Static seed CSV files | All dimensions |
| `manual` | Manually entered via UI/API | All dimensions |
| `foxxed` | Migrated from Foxxed system | dim_protocols |
| `automated_discovery` | Discovered by automated processes | dim_protocol_contracts |
| `legacy_migration` | Migrated from legacy DBT models | All dimensions |

---

## Natural Keys vs Surrogate Keys

### Design Decision: Seeds Use Natural Keys

**Seeds store natural business keys:**
- `protocol` (not `protocol_id`) - e.g., "circle", "tether"
- `chain` (not `artemis_chain_id`) - e.g., "ethereum", "polygon"
- `vm_type` - e.g., "evm", "move", "svm"

**Why?**
1. **Human-readable**: Easy to maintain and review
2. **Single source of truth**: `artemis_chain_id` generated via JOIN to `dim_chains`
3. **No drift**: If surrogate key formula changes in dim_chains, protocol_contracts automatically inherits
4. **Validation**: JOIN will fail if chain doesn't exist in dim_chains

**Generation happens in BRONZE:**
```sql
-- bronze_protocol_contracts_seed.sql
select
    pc.protocol,
    pc.chain,
    pc.vm_type,

    -- Get artemis_chain_id from dim_chains (single source of truth)
    dc.artemis_chain_id,

    -- Generate contract_id using the authoritative artemis_chain_id
    concat(dc.artemis_chain_id, ':', lower(pc.contract_address)) as contract_id,

    lower(pc.contract_address) as contract_address,
    -- ... rest of fields

from {{ ref("raw_protocol_contracts_seed") }} pc
inner join {{ ref("gold_chains_metadata") }} dc
    on pc.chain = dc.chain
    and pc.vm_type = dc.vm_type
    and dc.is_current = true
```

**SILVER/GOLD store both:**
- Natural keys (`protocol`, `chain`) for human-readable queries
- Surrogate keys (`protocol_id`, `artemis_chain_id`) for FK relationships
- Rename `protocol` → `protocol_id` in BRONZE for consistency with dimension naming conventions

---

## Implementation Notes

### Attribute Hash Computation

The `attribute_hash` field captures changes to mutable fields for SCD Type 2 tracking.

#### dim_protocols
```sql
md5(
    concat_ws(
        '|',
        coalesce(protocol_id, ''),
        coalesce(protocol_name, ''),
        coalesce(protocol_name_clean, ''),
        coalesce(to_json(aliases)::varchar, ''),
        coalesce(protocol_type, ''),
        coalesce(category_code, ''),
        coalesce(sub_category_code, ''),
        coalesce(legacy_artemis_application_id, ''),
        coalesce(coingecko_id, ''),
        coalesce(cast(ecosystem_id as varchar), ''),
        coalesce(cast(defillama_protocol_id as varchar), ''),
        coalesce(cast(is_visible as varchar), ''),
        coalesce(token_symbol, ''),
        coalesce(icon_url, ''),
        coalesce(description, ''),
        coalesce(website_url, ''),
        coalesce(github_url, ''),
        coalesce(x_handle, ''),
        coalesce(discord_handle, ''),
        coalesce(developer_org, ''),
        coalesce(developer_contact_email, ''),
        coalesce(developer_contact_x, ''),
        coalesce(last_updated_by, ''),
        coalesce(source_system, ''),
        coalesce(to_json(metadata_json)::varchar, '')
    )
) as attribute_hash
```

#### dim_protocol_contracts
```sql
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
) as attribute_hash
```

#### dim_protocol_special_addresses
```sql
md5(
    concat_ws(
        '|',
        coalesce(protocol_id, ''),
        coalesce(relationship_type, ''),
        coalesce(relationship_subtype, ''),
        coalesce(description, ''),
        coalesce(address_label, ''),
        coalesce(cast(is_active as varchar), ''),
        coalesce(source_system, '')
    )
) as attribute_hash
```

### Composite Key Generation

```sql
-- contract_id
concat(artemis_chain_id, ':', contract_address) as contract_id

-- special_address_id
concat(artemis_chain_id, ':', protocol_id, ':', special_address) as special_address_id
```

### Address Normalization

All Ethereum addresses must be lowercased in Bronze layer:

```sql
lower(contract_address)::varchar(16777216) as contract_address
lower(deployer_address)::varchar(16777216) as deployer_address
lower(special_address)::varchar(16777216) as special_address
```

### Alias Generation (Python)

```python
def generate_aliases(protocol_name: str, symbol: str) -> List[str]:
    """Generate common aliases for protocol."""
    aliases = [protocol_name]

    # Add symbol variations
    if symbol:
        aliases.extend([symbol.upper(), symbol.lower()])

    # Add name variations
    aliases.append(protocol_name.replace(' ', ''))
    aliases.append(protocol_name.replace(' Protocol', ''))
    aliases.append(protocol_name.replace(' Finance', ''))

    # Remove duplicates
    return list(set(aliases))
```

### Protocol Name Cleaning (Python)

```python
import re

def clean_protocol_name(name: str) -> str:
    """Generate normalized protocol name."""
    # Lowercase
    cleaned = name.lower()
    # Replace spaces with underscores
    cleaned = cleaned.replace(' ', '_')
    # Remove special characters except underscores
    cleaned = re.sub(r'[^a-z0-9_]', '', cleaned)
    return cleaned
```

---

**Document Version:** 1.0
**Last Updated:** 2026-01-05
**Next Review:** After stakeholder approval
