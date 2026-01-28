# Migrate Chain to NextGen DBT

Systematically migrate a blockchain from the legacy `models/staging/<chain>` location to the nextgen medallion architecture in `nextgen_dbt/models/chains/evm/<chain>/<provider>/`.

## Overview

This workflow guides you through migrating a chain's core data pipeline (blocks, transactions, events/logs, traces) from the legacy dbt structure to the new medallion architecture (RAW → BRONZE → SILVER → GOLD).

**Key Concept:** Everything in `models/staging/` is legacy code. The nextgen architecture lives in `nextgen_dbt/`.

---

## Phase 1: Gather Context

### Step 1.1: Identify the Chain

Ask the user:
- **What chain are you migrating?** (e.g., bsc, arbitrum, optimism)
- The legacy code should be at `models/staging/<chain>/`

### Step 1.2: Add Legacy Code to Context

**Request from user:**
```
Please add the entire legacy chain folder to context:
/Users/chris/Projects/dbt/models/staging/<chain>/
```

### Step 1.3: Identify the Data Provider

Read the legacy model files to determine the data provider. Look for patterns like:
- `clean_flipside_evm_events('<chain>')` → **Flipside**
- `source('<CHAIN>_FLIPSIDE', ...)` → **Flipside**
- `source('<CHAIN>_DUNE', ...)` → **Dune**
- `source('PROD_LANDING', 'raw_<chain>_*_parquet')` → **Goldsky**

**Provider determines the reference implementation:**

| Provider | Reference Chain | Reference Path |
|----------|-----------------|----------------|
| **Flipside** | Ethereum | `nextgen_dbt/models/chains/evm/ethereum/flipside/` |
| **Dune** | Kaia | `nextgen_dbt/models/chains/evm/kaia/dune/` |
| **Goldsky** | Plasma or Abstract | `nextgen_dbt/models/chains/evm/plasma/goldsky/` or `nextgen_dbt/models/chains/evm/abstract/goldsky/` |

### Step 1.4: Verify Source Access and Schema (CRITICAL - Do This FIRST!)

**Before writing any code**, verify that the source tables exist and understand their actual schema:

```sql
-- 1. Verify database/schema/table access
SHOW DATABASES LIKE '<CHAIN>_FLIPSIDE';  -- or _DUNE
SHOW TABLES IN <CHAIN>_FLIPSIDE.CORE;

-- 2. Get actual column schemas for ALL four tables
DESCRIBE TABLE <CHAIN>_FLIPSIDE.CORE.fact_blocks;
DESCRIBE TABLE <CHAIN>_FLIPSIDE.CORE.fact_transactions;
DESCRIBE TABLE <CHAIN>_FLIPSIDE.CORE.fact_event_logs;
DESCRIBE TABLE <CHAIN>_FLIPSIDE.CORE.fact_traces;

-- 3. Verify warehouse exists
SHOW WAREHOUSES LIKE 'NEXT_GEN%';
```

**Why this matters:**
- Snowflake error 002043 ("Object does not exist") is vague and doesn't tell you WHAT is missing
- Different chains may have different columns (e.g., BSC lacks `authorization_list` from EIP-7702)
- Warehouse names must match exactly - use `NEXT_GEN_XL` not placeholder values

**Document any schema differences** from the reference implementation for NULL-padding in RAW layer.

### Step 1.5: Read Reference Implementation

Based on the provider, read the corresponding reference implementation to understand the patterns:

```
Read all files in: nextgen_dbt/models/chains/evm/<reference_chain>/<provider>/
```

Also read the provider-specific migration guide:
- **Flipside**: `nextgen_dbt/documentation/agents/FLIPSIDE_CHAIN_MIGRATION_GUIDE.md`
- **Dune**: `nextgen_dbt/documentation/agents/DUNE_CHAIN_MIGRATION_GUIDE.md`
- **Goldsky**: `nextgen_dbt/documentation/agents/GOLDSKY_CHAIN_MIGRATION_GUIDE.md`

---

## Phase 1.5: Troubleshooting "Object Does Not Exist" Errors

**Run this phase if RAW layer fails with "Object does not exist" errors.**

Snowflake's error 002043 is unhelpfully vague - it doesn't specify whether the database, schema, table, column, or **warehouse** is missing. Use these steps to diagnose.

### Step 1.5.0: Check Warehouse First (Most Common Issue!)

**The most common cause is a non-existent warehouse.** Check the `snowflake_warehouse` config in your models:

```sql
-- List available warehouses
SHOW WAREHOUSES;
```

If the warehouse in your model config doesn't exist, update it to use an existing one (e.g., `NEXT_GEN_XL`):

```sql
-- In model config:
snowflake_warehouse='NEXT_GEN_XL',
pre_hook=[dynamic_warehouse_prehook('NEXT_GEN_XL', 'NEXT_GEN_XL')],
```

**Do NOT use placeholder warehouse names like `var("warehouse", "NEXTGEN")` unless that warehouse exists.**

### Step 1.5.1: Verify Source Access

Run these diagnostic queries in Snowflake:

```sql
-- Check if database exists and is accessible
SHOW DATABASES LIKE '<CHAIN>_FLIPSIDE';  -- or _DUNE for Dune sources

-- Check if schema exists
SHOW SCHEMAS IN <CHAIN>_FLIPSIDE;

-- Check if tables exist
SHOW TABLES IN <CHAIN>_FLIPSIDE.CORE;  -- or appropriate schema

-- If tables exist, check actual columns
DESCRIBE TABLE <CHAIN>_FLIPSIDE.CORE.fact_blocks;
DESCRIBE TABLE <CHAIN>_FLIPSIDE.CORE.fact_transactions;
DESCRIBE TABLE <CHAIN>_FLIPSIDE.CORE.fact_event_logs;
DESCRIBE TABLE <CHAIN>_FLIPSIDE.CORE.fact_traces;
```

### Step 1.5.2: Get Schema Samples

If tables exist, download sample data to understand the actual schema:

```sql
-- Get sample data as CSV (run each and export)
SELECT * FROM <CHAIN>_FLIPSIDE.CORE.fact_blocks LIMIT 10;
SELECT * FROM <CHAIN>_FLIPSIDE.CORE.fact_transactions LIMIT 10;
SELECT * FROM <CHAIN>_FLIPSIDE.CORE.fact_event_logs LIMIT 10;
SELECT * FROM <CHAIN>_FLIPSIDE.CORE.fact_traces LIMIT 10;
```

**Add these CSVs to context** for the agent to analyze.

### Step 1.5.3: Compare with Reference Schema

Compare the actual schema against the reference implementation:

```sql
-- Reference schema (Ethereum for Flipside)
DESCRIBE TABLE ETHEREUM_FLIPSIDE.CORE.fact_blocks;
DESCRIBE TABLE ETHEREUM_FLIPSIDE.CORE.fact_transactions;
```

**Key differences to look for:**
- **Missing columns:** Ethereum-specific columns that don't exist on the target chain
  - Beacon Chain columns: `parent_beacon_block_root`, `withdrawals`, `withdrawals_root`
  - EIP-4844 blob columns: `blob_gas_used`, `excess_blob_gas`, `blob_versioned_hashes`, `max_fee_per_blob_gas`
  - Prague upgrade columns: `requests_hash`, `authorization_list`
- **Different column names:** Provider variations in naming
- **Different types:** Type mismatches between chains

### Step 1.5.4: Adjust RAW Layer for Schema Differences

For columns that exist in reference but NOT in the target chain, NULL-pad them:

```sql
-- Example: BSC doesn't have EIP-4844 columns
null::number(38,0) as blob_gas_used,
null::number(38,0) as excess_blob_gas,
null::variant as blob_versioned_hashes,
```

For columns that exist in target but NOT in reference, either:
1. Add them (if useful for downstream processing)
2. Exclude them (if chain-specific and not needed)

**Goal:** RAW layer output schema must be compatible with Bronze layer expectations.

### Step 1.5.5: Common Schema Differences by Chain Type

| Chain Type | Missing Columns | Notes |
|------------|-----------------|-------|
| **Non-Ethereum L1s** (BSC, Avalanche) | `parent_beacon_block_root`, `withdrawals*`, blob columns | No Beacon Chain or 4844 |
| **Pre-Dencun forks** | blob columns | No EIP-4844 support |
| **L2s** | May have extra L1 fee columns | Add these, don't remove |
| **Older chains** | `access_list`, signature fields | Pre-EIP-2930 |

---

## Phase 2: Dimension Table Setup

### Step 2.1: Add Chain to chains_seed.csv

**File location:** `nextgen_dbt/models/dimensions/chains/seeds/chains_seed.csv`

**Required information** (gather from legacy code, CoinGecko, or block explorer):

| Field | Description | Example |
|-------|-------------|---------|
| `chain` | Lowercase identifier | `bsc` |
| `vm_type` | Virtual machine type | `evm` |
| `chain_id_format` | Chain ID format | `eip155` |
| `chain_id_number` | EIP-155 chain ID | `56` |
| `legacy_chain_agnostic_id` | Format:number | `eip155:56` |
| `native_token_symbol` | Native token symbol | `BNB` |
| `native_token_decimals` | Token decimals | `18` |
| `chain_type` | L1 or L2 | `layer-1` |
| `chain_category` | Category | `smart-contracts` |
| `coingecko_id` | CoinGecko ID | `binancecoin` |
| `gas_token_symbol` | Gas token (often same as native) | `BNB` |
| `gas_token_decimals` | Gas token decimals | `18` |
| `gas_token_coingecko_id` | CoinGecko ID for gas token | `binancecoin` |
| `display_name` | Display name | `BNB Smart Chain` |
| `block_explorer_url` | Block explorer URL | `https://bscscan.com` |
| `is_stablecoin_supported` | Stablecoin support | `TRUE` |
| `is_bam_supported` | BAM support | `TRUE` |
| `is_expensive` | Expensive chain flag | `FALSE` |
| `is_testnet` | Testnet flag | `FALSE` |
| `is_active` | Active flag | `TRUE` |
| `added_by` | Your username | `<username>` |

**For L2 chains only:**
- `settlement_chain_id` - Chain ID of settlement layer (e.g., `1` for Ethereum)
- `tech_stack` - Technology stack (e.g., `op-stack`, `zk-stack`, `arbitrum-nitro`)
- `da_layer` - Data availability layer (e.g., `ethereum`, `celestia`)

### Step 2.2: Build the Dimension Table

```bash
cd ~/dbt/nextgen_dbt
source ../syncenv  # Answer 'n' to keep dev schema

# Load seed
dbt seed --select chains_seed

# Build dimension table
dbt run --select +gold_chains_metadata
```

### Step 2.3: Verify the Chain Entry

```sql
SELECT artemis_chain_id, chain, vm_type, chain_id_number,
       native_token_symbol, gas_token_symbol, is_current
FROM GOLD.CHAINS_METADATA.chains
WHERE chain = '<chain_name>' AND is_current = true;
```

---

## Phase 3: Create Directory Structure

### Step 3.1: Create the Chain Folder

```bash
mkdir -p nextgen_dbt/models/chains/evm/<chain>/<provider>/{raw,bronze,silver,gold}
```

### Step 3.2: Target Structure

```
nextgen_dbt/models/chains/evm/<chain>/<provider>/
├── raw/
│   ├── <chain>_sources.yml
│   ├── raw_<chain>_blocks.sql
│   ├── raw_<chain>_transactions.sql
│   ├── raw_<chain>_events.sql
│   ├── raw_<chain>_traces.sql
│   └── schema.yml
├── bronze/
│   ├── bronze_<chain>_blocks.sql
│   ├── bronze_<chain>_transactions.sql
│   ├── bronze_<chain>_events.sql
│   ├── bronze_<chain>_traces.sql
│   └── schema.yml
├── silver/
│   ├── silver_<chain>_blocks.sql
│   ├── silver_<chain>_transactions.sql
│   ├── silver_<chain>_events.sql
│   ├── silver_<chain>_traces.sql
│   └── schema.yml
└── gold/
    ├── gold_<chain>_blocks.sql
    ├── gold_<chain>_transactions.sql
    ├── gold_<chain>_events.sql
    ├── gold_<chain>_traces.sql
    └── schema.yml
```

---

## Phase 4: Implement Medallion Layers

### Layer Rules (CRITICAL - Non-Negotiable)

| Layer | Purpose | Allowed | Forbidden |
|-------|---------|---------|-----------|
| **RAW** | Source extraction | Type casting, deduplication, test mode | Renames, LOWER(), transformations |
| **BRONZE** | Transformations | ALL transforms, LOWER(), hex conversions, hashing | Joins to data tables (except gold_chains_metadata) |
| **SILVER** | Enrichment | Joins for enrichment, minimal transforms | Heavy transformations |
| **GOLD** | Production views | Thin SELECT from Silver, business flags | Heavy transforms, joins |

### Step 4.1: RAW Layer

**Purpose:** Extract all columns AS-IS from source. Type cast for schema safety. NO transformations.

**Key patterns by provider:**

**Flipside:**
```sql
{{ config(
    materialized="incremental",
    unique_key="block_number",
    incremental_strategy="delete+insert",
    cluster_by=["block_timestamp::date"],
    snowflake_warehouse='NEXT_GEN_XL',
    pre_hook=[dynamic_warehouse_prehook('NEXT_GEN_XL', 'NEXT_GEN_XL')],
    database="RAW",
    schema="<CHAIN>"
) }}

{% set lookback_days = 5 %}

select
    block_number::number(38,0) as block_number,
    block_timestamp::timestamp_ntz(9) as block_timestamp,
    -- ... columns AS-IS with type casting
from {{ source('<CHAIN>_FLIPSIDE', 'fact_blocks') }}
where 1=1
    {% if is_incremental() %}
        and {{ build_date_cte_filter(
            date_column='block_timestamp',
            lookback_days=lookback_days
        ) }}
    {% endif %}
    {{ test_mode_filter(timestamp_column='block_timestamp') }}
```

### Step 4.2: BRONZE Layer

**Purpose:** Apply ALL chain-specific transformations. This is the transformation powerhouse.

**Key transformations:**
- Address normalization: `LOWER()` all address columns
- Block date computation: `block_timestamp::date as block_date`
- Chain metadata: Cross join to `gold_chains_metadata`
- Row hashing: `md5(concat_ws('|', ...))` for mutable fields only
- **Flipside-specific**: Gas prices in Gwei → multiply by 1e9 for Wei
- **Dune-specific**: Timezone conversion LA → UTC, hex conversions
- **Goldsky-specific**: Parquet extraction, topics array from comma-separated string

### Step 4.3: SILVER Layer

**Purpose:** Finalize VM-agnostic schema. Enrichment if needed.

**Key patterns:**
- Simple pass-through from Bronze (most cases)
- **Goldsky only**: Join events to transactions for tx addresses
- UNION genesis transactions (Ethereum only)
- Schema MUST match reference chain exactly

### Step 4.4: GOLD Layer

**Purpose:** Production-ready views with business logic flags.

**Key patterns:**
- Thin SELECT from Silver
- Add business flags: `is_gas_fee`, `is_native_transfer_from_tx`, etc.
- Add test mode filtering (30-day window)
- `materialized="view"` (no incremental needed)

---

## Phase 4.5: Create schema.yml Files (REQUIRED)

**Every layer needs a schema.yml file** with model definitions, column descriptions, and tests.

### Step 4.5.1: Reference Implementation

Copy and adapt schema.yml files from the reference chain:

```bash
# For Flipside chains, copy from Ethereum
cp nextgen_dbt/models/chains/evm/ethereum/flipside/raw/schema.yml \
   nextgen_dbt/models/chains/evm/<chain>/<provider>/raw/schema.yml

# Repeat for bronze, silver, gold layers
```

### Step 4.5.2: Update Model Names

In each schema.yml, update:
- Model names: `raw_ethereum_blocks` → `raw_<chain>_blocks`
- Descriptions: Update chain-specific references
- Database/schema paths in config blocks

### Step 4.5.3: Standard Column Definitions

**Use consistent descriptions across chains.** Key columns have standardized definitions:

| Column | Standard Description |
|--------|---------------------|
| `block_number` | "Sequential counter representing the position of a block in the blockchain since genesis (block 0)" |
| `block_timestamp` | "UTC timestamp when the block was produced by validators/miners" |
| `block_date` | "Date extracted from block_timestamp for clustering and optimized joins" |
| `transaction_hash` | "Unique 66-character identifier for the transaction (0x + 64 hex chars)" |
| `artemis_chain_id` | "Immutable Artemis chain ID for PK/FK relationships (primary identifier)" |
| `vm_type` | "Chain-defined VM type from dimension table (evm, movevm, hypercore, etc.)" |
| `source_row_hash` | "MD5 hash of mutable/correctable content fields for incremental change detection" |

### Step 4.5.4: Chain-Specific Column Notes

Document NULL-padded columns in schema.yml:

```yaml
columns:
  - name: authorization_list
    description: "EIP-7702 authorization entries - NULL for BSC (not supported)"
    data_type: variant
```

### Step 4.5.5: Required schema.yml Files

Ensure ALL four layers have schema.yml:
- `raw/schema.yml` - Source column definitions
- `bronze/schema.yml` - Transformed column definitions
- `silver/schema.yml` - (if used) Enriched column definitions
- `gold/schema.yml` - Production column definitions with tests

---

## Phase 5: Unified Layer Integration

### Step 5.1: Add Chain to dbt_project.yml

**File:** `nextgen_dbt/dbt_project.yml`

Add the chain to the `evm_chains` variable:

```yaml
vars:
  evm_chains:
    - name: ethereum
      model_ref: gold_ethereum
      fact_types: [blocks, events, transactions, traces]
    - name: kaia
      model_ref: gold_kaia
      fact_types: [blocks, events, transactions, traces]
    # Add new chain:
    - name: <chain>
      model_ref: gold_<chain>
      fact_types: [blocks, events, transactions, traces]
```

### Step 5.2: Schema Compatibility Test

**CRITICAL:** Run this before building unified layer:

```sql
SELECT * FROM GOLD.ETHEREUM.gold_ethereum_transactions
UNION ALL
SELECT * FROM GOLD.<CHAIN>.gold_<chain>_transactions
LIMIT 0;
```

If this fails, fix schema alignment in Silver layer.

---

## Phase 6: Validation and Testing

### Step 6.1: Build Each Layer

```bash
cd ~/dbt/nextgen_dbt
source ../syncenv

# Build each layer incrementally
dbt run --select chains.evm.<chain>.raw.* --vars '{"test_mode": true}'
dbt run --select chains.evm.<chain>.bronze.* --vars '{"test_mode": true}'
dbt run --select chains.evm.<chain>.silver.* --vars '{"test_mode": true}'
dbt run --select chains.evm.<chain>.gold.* --vars '{"test_mode": true}'

# Build unified layer
dbt run --select chains.evm.all.* --vars '{"test_mode": true}'
```

### Step 6.2: Row Count Validation

```sql
-- Compare with legacy (if applicable)
SELECT 'legacy' as source, COUNT(*) as tx_count
FROM PC_DBT_DB.PROD.fact_<chain>_transactions
WHERE block_timestamp >= CURRENT_DATE - 30

UNION ALL

SELECT 'nextgen' as source, COUNT(*) as tx_count
FROM GOLD.<CHAIN>.gold_<chain>_transactions
WHERE block_date >= CURRENT_DATE - 30;
```

---

## Phase 7: Surface and Categorize Hardcoded Contract Addresses

### Step 7.1: Scan Legacy Code for Contract Addresses

Search all legacy chain files for hardcoded contract addresses:

```bash
grep -r "0x[a-fA-F0-9]\{40\}" models/staging/<chain>/
```

### Step 7.2: Read the Protocol Contracts Classification Guide

**IMPORTANT:** Before categorizing any contract, read the README:
`nextgen_dbt/models/dimensions/protocol_contracts/README.md`

This document defines the **Three-Tier Classification System**:

```
Level 1: contract_type (WHAT it is)
    ↓
Level 2: contract_subtype (HOW it's implemented)
    ↓
Level 3: asset_class (Economic function - tokens only)
```

### Step 7.3: Classify Each Contract Address

For each discovered address, determine its classification:

#### Level 1: contract_type
| Type | Description | Examples |
|------|-------------|----------|
| `token` | Token contracts | USDC, WETH, UNI |
| `bridge` | Cross-chain bridges | Wormhole, LayerZero |
| `treasury` | Treasury/reserve addresses | Circle reserves, DAO treasuries |
| `pool` | Liquidity pools | Uniswap pools, Curve pools |
| `router` | DEX routers | Uniswap Router, 1inch |

#### Level 2: contract_subtype (for tokens)
| Subtype | Description |
|---------|-------------|
| `erc20` | Standard ERC-20 tokens |
| `bep20` | BSC BEP-20 tokens |
| `trc20` | Tron TRC-20 tokens |

#### Level 3: asset_class (for tokens only)
| Asset Class | Description | Examples |
|-------------|-------------|----------|
| `stablecoin` | Fiat-backed or algorithmic | USDC, USDT, DAI |
| `wrapped_token` | Wrapped native tokens | WETH, WBNB, WAVAX |
| `governance_token` | Protocol governance | UNI, AAVE, COMP |
| `lp_token` | Liquidity provider tokens | UNI-V2 LP |
| `yield_bearing` | Interest-bearing tokens | aUSDC, stETH |
| `rwa` | Real-world assets | BUIDL, BENJI |

### Step 7.4: Research Unknown Contracts

Use web search to identify unknown contract addresses:

1. **Search block explorer:** `<address> <chain>scan` (e.g., "0x123... bscscan")
2. **Search CoinGecko:** Find token metadata, decimals, protocol
3. **Search protocol docs:** Identify if it's a router, pool, or special contract

**Key information to gather:**
- Token symbol and name
- Decimals
- Protocol/issuer (for `protocol_code` field)
- Contract purpose (stablecoin, wrapped token, governance, etc.)

### Step 7.5: Check for Duplicates in Seed

**CRITICAL:** Before adding, verify the address is not already in the seed:

```bash
grep -i "<address>" nextgen_dbt/models/dimensions/protocol_contracts/seeds/protocol_contracts_seed.csv
```

### Step 7.6: Add Contracts to Protocol Contracts Seed

**File:** `nextgen_dbt/models/dimensions/protocol_contracts/seeds/protocol_contracts_seed.csv`

**Format:**
```csv
protocol_code,chain,vm_type,contract_address,contract_type,contract_subtype,asset_class,token_symbol,token_name,decimals,deployment_block,deployment_date,deployment_tx_hash,deployer_address,description,parent_contract_address,destination_chain_id,destination_chain,destination_vm_type,bridge_direction,is_proxy,implementation_address,is_active,deprecated_date,replacement_contract_id,source_system,source_identifier,first_observed_run_id
```

**Examples:**

```csv
# Stablecoin token
tether,bsc,evm,0x55d398326f99059ff775485246999027b3197955,token,erc20,stablecoin,USDT,,18,,,,,USDT stablecoin contract on bsc,,,,,,,,True,,,legacy_migration,bsc_usdt,

# Wrapped native token
wbnb,bsc,evm,0xbb4cdb9cbd36b01bd1cbaebf2de08d9173bc095c,token,bep20,wrapped_token,WBNB,Wrapped BNB,18,,,,,Wrapped BNB - wrapped native token on BSC,,,,,,,,True,,,legacy_migration,bsc_wbnb,

# Bridge contract
wormhole,ethereum,evm,0x3ee18b2214aff97000d974cf647e7c347e8fa585,bridge,wormhole,,,,,,,,Wormhole USDC Bridge,0xa0b86991c6218b36c1d19d4a2e9eb0ce3606eb48,polygon,evm,bidirectional,,,True,,,legacy_migration,eth_wormhole_usdc,

# Treasury/reserve
circle,ethereum,evm,0x55fe002aeff02f77364de339a1292923a15844b8,treasury,reserve,,,,,,,,Circle USDC Reserve,0xa0b86991c6218b36c1d19d4a2e9eb0ce3606eb48,,,,,,,True,,,legacy_migration,eth_circle_reserve,
```

**Key rules:**
- `contract_address` must be **lowercase**
- `asset_class` is **only for tokens** (NULL for bridges, treasuries, etc.)
- Use `legacy_migration` for `source_system`
- Use `<chain>_<symbol>` pattern for `source_identifier`

### Step 7.7: Build Protocol Contracts Dimension

After adding contracts:

```bash
cd ~/dbt/nextgen_dbt
source ../syncenv

# Reload seed
dbt seed --select protocol_contracts_seed --full-refresh

# Rebuild dimension
dbt run --select +gold_protocol_contracts --full-refresh
```

---

## Phase 8: Cleanup and Documentation

### Step 8.1: Create Development Assets (Optional)

```bash
mkdir -p nextgen_dbt/models/chains/evm/<chain>/<provider>/development_assets/
```

Add any chain-specific documentation:
- `<CHAIN>_SPECIFIC_CONDITIONALS.md` - Chain-specific patterns found in legacy
- `LEGACY_FLOW_SUMMARY.md` - Summary of legacy implementation

### Step 8.2: Update PR Description

Include in your PR:
- Chain name and provider
- Row count comparisons
- Any special handling required
- Post-merge dbt commands

---

## Quick Reference: Provider-Specific Patterns

### Flipside (Reference: Ethereum)

**Gas Price:** Multiply by 1e9 (Gwei → Wei)
```sql
rt.gas_price * 1e9 as gas_price
```

**Block Date:** Compute from timestamp
```sql
rt.block_timestamp::date as block_date
```

**TX Addresses in Events:** Use `origin_from_address`/`origin_to_address`
```sql
lower(re.origin_from_address)::varchar as tx_from_address
```

### Dune (Reference: Kaia)

**Timezone:** Convert LA → UTC
```sql
CONVERT_TIMEZONE('America/Los_Angeles', 'UTC', BLOCK_TIME)::timestamp_ntz
```

**Reserved Keywords:** Quote `FROM`, `TO`
```sql
"FROM"::varchar as "FROM"
```

**Transaction Types:** Parse string → numeric
```sql
case when rt.TYPE = 'TxTypeLegacyTransaction' then 0 ...
```

### Goldsky (Reference: Abstract)

**Parquet Access:**
```sql
parquet_raw:column_name::type
```

**Topics Array:** Split comma-separated string
```sql
split_part(re.topics, ',', 1) as topic_0
```

**TX Addresses:** Join in Silver (not available in logs)

---

## Common Pitfalls

1. **Don't forget to add chain to chains_seed.csv first**
2. **Don't transform data in RAW layer** - keep AS-IS
3. **Don't skip address normalization** - ALL addresses must be `LOWER()` in Bronze
4. **Don't include immutable fields in hash** - only hash mutable columns
5. **Don't forget test mode filtering** - add to RAW and GOLD layers
6. **Match schema exactly** - UNION ALL requires identical column order and types
7. **Don't assume schema parity across chains** - Ethereum has Beacon Chain and EIP-4844 columns that other chains lack. Use Step 1.4 to verify schema BEFORE writing code.
8. **Snowflake error 002043 is vague** - It doesn't tell you what's missing. Check warehouse FIRST, then run DESCRIBE TABLE queries to diagnose.
9. **Use existing warehouses** - Don't use placeholder warehouse names. Use `NEXT_GEN_XL` or check `SHOW WAREHOUSES` for available options.
10. **Don't skip schema.yml files** - Every layer needs a schema.yml with model definitions, column descriptions, and tests. Copy from reference implementation and adapt.

---

## Example Invocation

```
/migrate-chain

I want to migrate BSC (Binance Smart Chain) to nextgen.
```

The agent will then:
1. Ask for legacy folder context
2. Identify provider (Flipside)
3. Guide through dimension setup
4. Help implement each medallion layer
5. Validate and test the migration
6. Surface any special contract addresses

---

## Phase 9: Configure Tests in schema.yml

> **PLACEHOLDER:** This section will be expanded with detailed testing guidance.

### Step 9.1: Test Types Overview

Tests are configured in `schema.yml` files and should include:

1. **Uniqueness tests** - Verify primary keys
2. **Not null tests** - Required columns
3. **Accepted values tests** - Enum columns
4. **Legacy comparison tests** - Validate against existing tables
5. **Custom data quality tests** - Business logic validation

### Step 9.2: Reference Test Patterns

See the Gold layer schema.yml files for test examples:
- `nextgen_dbt/models/chains/evm/ethereum/flipside/gold/schema.yml`

Example legacy comparison test:
```yaml
tests:
  - compare_to_legacy:
      tags: ['legacy_comparison']
      config:
        enabled: "{{ var('run_legacy_comparison', false) }}"
      legacy_table: fact_<chain>_transactions
      unique_key: [transaction_hash]
      include_columns: [from_address, to_address, value]
```

### Step 9.3: Running Tests

```bash
# Run all tests for a chain
dbt test --select chains.evm.<chain>

# Run specific test tags
dbt test --select tag:legacy_comparison --vars '{"run_legacy_comparison": true}'
```

### Step 9.4: TODO - Detailed Test Configuration

<!--
TODO: Add detailed guidance for:
- Configuring uniqueness tests per model
- Setting up not_null tests for required columns
- Creating custom data quality tests
- Legacy comparison test setup and tuning
- Test coverage requirements per layer
-->
