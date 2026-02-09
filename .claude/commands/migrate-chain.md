# Migrate Chain to NextGen DBT

Systematically migrate a blockchain from the legacy `models/staging/<chain>` location to the nextgen medallion architecture in `nextgen_dbt/models/chains/evm/<chain>/<provider>/`.

---

## Phase 0.0: Initial Setup and Scoping

### Step 0.0.1: Confirm Migration Scope

Before starting, confirm with the user:

1. **What chain are you migrating?** (e.g., bsc, arbitrum, optimism)
2. **Is this a brand new chain?** (no legacy tables exist) or **migrating existing legacy code?**
3. **Which tables need to be migrated?**
   - [ ] Blocks
   - [ ] Transactions
   - [ ] Events
   - [ ] Traces

   *Note: Most chains need all four. Some chains (like Abstract) don't have traces.*

4. **Where is the legacy code?** (if migrating from legacy)
   - Default: `models/staging/<chain>/`
   - Confirm the path with user

**If this is a NEW CHAIN** (no legacy tables):
- Skip legacy analysis steps (Phase 1.2, Phase 4.3, Step 10)
- Skip `compare_to_legacy` tests in Phase 9
- Focus on reference implementation patterns

**If MIGRATING from legacy:**
- Follow all phases including legacy analysis
- Use legacy code to inform implementation decisions
- Include legacy comparison tests

### Step 0.0.2: Snowflake Warehouse Setup

Before starting migration work, verify that the required Snowflake warehouses exist.

**Check if these warehouses exist:**
```sql
SHOW WAREHOUSES LIKE 'NEXT_GEN%';
```

**Required warehouses:**
- `NEXT_GEN_XL` - For full refreshes and large operations
- `NEXT_GEN_SMALL` - For incremental runs and testing

**If warehouses don't exist**, provide the user with SQL to run manually:

```sql
-- Create XL warehouse (for full refresh and production runs)
CREATE WAREHOUSE NEXT_GEN_XL
  WITH WAREHOUSE_SIZE = 'XLARGE'
  AUTO_SUSPEND = 60
  AUTO_RESUME = TRUE
  INITIALLY_SUSPENDED = TRUE;

-- Create SMALL warehouse (for incremental/test runs)
CREATE WAREHOUSE NEXT_GEN_SMALL
  WITH WAREHOUSE_SIZE = 'SMALL'
  AUTO_SUSPEND = 60
  AUTO_RESUME = TRUE
  INITIALLY_SUSPENDED = TRUE;
```

**CHECKPOINT:** Wait for user confirmation that warehouses are set up before proceeding.

**Note:** Some chains may use chain-specific warehouses like `NEXTGEN_<CHAIN>_XL`. Check reference implementations for the provider (especially for Goldsky chains).

---

## Phase 0.1: Environment Setup

Before running any SQL or dbt commands, set up your environment:

### Step 0.1.1: Initialize Environment

```bash
# 1. Navigate to the dbt root directory
cd ~/dbt

# 2. Run syncenv and ALLOW dropping the dev schema (press 'y')
source syncenv
# When prompted "Would you like to drop your dev schema?", answer 'y'

# 3. Navigate to nextgen_dbt for all dbt commands
cd nextgen_dbt
```

**All dbt commands in this guide should be run from `~/dbt/nextgen_dbt/`**

### Step 0.1.2: Running SQL Queries

After running `source syncenv` once, you have two options for executing SQL:

**Option A: SnowSQL CLI**
```bash
# Connect to Snowflake
snowsql -a <account> -u <username>

# Run queries directly
SELECT * FROM <CHAIN>_FLIPSIDE.CORE.fact_blocks LIMIT 10;
```

**Option B: Python Script with Snowflake Connector**
```python
import snowflake.connector
import os

conn = snowflake.connector.connect(
    user=os.environ['SNOWFLAKE_USER'],
    password=os.environ['SNOWFLAKE_PASSWORD'],
    account=os.environ['SNOWFLAKE_ACCOUNT'],
    warehouse='NEXT_GEN_XL',
    database='RAW',
    schema='PUBLIC'
)

cursor = conn.cursor()
cursor.execute("SELECT * FROM BSC_FLIPSIDE.CORE.fact_blocks LIMIT 10")
for row in cursor:
    print(row)
```

**Tip:** Use Python scripts for schema discovery queries (DESCRIBE TABLE, SHOW TABLES) to save query results for analysis.

### Step 0.1.3: Environment Verification

Verify your environment is correctly set up:

```bash
# Check you're in the right directory
pwd  # Should show ~/dbt/nextgen_dbt

# Verify dbt can connect
dbt debug

# Verify Snowflake access
snowsql -q "SELECT CURRENT_USER(), CURRENT_ROLE(), CURRENT_WAREHOUSE();"
```

---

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

**⚠️ NEW CHAINS ONLY:** If this is a brand new chain with no legacy tables, skip to Step 1.3 and identify the provider based on user input or available data sources.

**For MIGRATING chains:**

**Request from user:**
```
Please add the entire legacy chain folder to context:
/Users/chris/Projects/dbt/models/staging/<chain>/
```

### Step 1.3: Identify the Data Provider

**For NEW CHAINS:** Ask the user which data provider will be used (Flipside, Dune, or Goldsky). This determines the reference implementation to follow.

**For MIGRATING chains:** Read the legacy model files to determine the data provider. Look for patterns like:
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

### Step 1.3.5: Identify Tack-In Files for Core Datasets (CRITICAL!)

**⚠️ NEW CHAINS:** Most new chains are "pure" with complete data directly from the source. You can typically skip this step unless the user indicates there are genesis transactions, backfills, or supplementary data sources. Document as "Chain is PURE (no tack-ins needed)."

**For MIGRATING chains:**

**Goal:** Identify any supplementary data files that must be combined with the four core datasets (blocks, transactions, events, traces) to make them complete.

**What are tack-in files?**

Tack-in files are supplementary datasets that get UNIONed or merged with core data to fill gaps. Not all chains have them - some chains are "pure" with complete data directly from the source.

**Example: Ethereum Genesis Transactions**

Ethereum has `raw_ethereum_genesis_transactions.sql` which contains 8,893 initial ETH allocations from launch day (July 29, 2015). These are NOT in Flipside's `fact_transactions` table, so they flow through:
- RAW: `raw_ethereum_genesis_transactions.sql` → extracts from parquet
- Bronze: `bronze_ethereum_genesis_transactions.sql` → applies transformations
- Silver: `silver_ethereum_transactions.sql` → UNIONs genesis with regular transactions

**Search for tack-in files:**

```bash
# List all legacy files
ls -la models/staging/<chain>/

# Search for patterns that suggest tack-in data
grep -l "genesis\|backfill\|historical\|pre_launch\|airdrop\|initial" models/staging/<chain>/*.sql
```

**Common tack-in patterns:**

| Core Dataset | Potential Tack-In Files | Why Needed |
|--------------|------------------------|------------|
| **Transactions** | Genesis allocations, pre-mine distributions, historical corrections | Initial token distributions not in transaction logs |
| **Blocks** | Genesis block data | Block 0 metadata may be special |
| **Events** | Pre-deployment events, migration events | Events from before current indexer coverage |
| **Traces** | Genesis traces, internal transaction backfills | Call traces for genesis activity |

**Check nextgen reference for tack-ins:**

```bash
# See if reference chain has tack-in files
ls nextgen_dbt/models/chains/evm/ethereum/flipside/raw/
ls nextgen_dbt/models/chains/evm/ethereum/flipside/bronze/
```

**Document tack-in requirements:**

```markdown
## Tack-In Files for <chain>

### Transactions:
- [ ] Genesis transactions needed? (Check if block 0 allocations exist in source)
- [ ] Historical backfills needed?
- [ ] Source: <parquet file / manual seed / other>

### Blocks:
- [ ] Genesis block special handling?

### Events:
- [ ] Pre-deployment events?

### Traces:
- [ ] Genesis traces?

### Conclusion:
- Chain is PURE (no tack-ins needed) ☐
- Chain requires tack-ins: <list files> ☐
```

**If tack-ins are needed:**
1. Identify the source data (parquet, seed file, manual entry)
2. Create RAW layer model to extract tack-in data
3. Create Bronze layer model to transform tack-in data (matching core schema)
4. Modify Silver layer to UNION tack-in with core data
5. Follow Ethereum's pattern: only include tack-ins on `--full-refresh`, skip on incremental

**If no tack-ins needed:**

Most chains are "pure" - proceed directly with core migration. Document that no tack-ins were identified.

### Step 1.4: Verify Source Access and Schema (CRITICAL - Do This FIRST!)

**Before writing any code**, verify that the source tables exist and understand their actual schema. The approach differs by provider:

**Flipside:**
```sql
SHOW DATABASES LIKE '<CHAIN>_FLIPSIDE';
SHOW TABLES IN <CHAIN>_FLIPSIDE.CORE;
DESCRIBE TABLE <CHAIN>_FLIPSIDE.CORE.fact_blocks;
DESCRIBE TABLE <CHAIN>_FLIPSIDE.CORE.fact_transactions;
DESCRIBE TABLE <CHAIN>_FLIPSIDE.CORE.fact_event_logs;
DESCRIBE TABLE <CHAIN>_FLIPSIDE.CORE.fact_traces;
```

**Dune:** (check `<chain>_sources.yml` for actual database/schema — naming varies)
```sql
SHOW DATABASES LIKE '<DB_NAME>';  -- e.g., 'zksync_dune'
SHOW TABLES IN <DB>.<SCHEMA>;    -- e.g., zksync_dune.kaia
DESCRIBE TABLE <DB>.<SCHEMA>.blocks;
DESCRIBE TABLE <DB>.<SCHEMA>.transactions;
DESCRIBE TABLE <DB>.<SCHEMA>.logs;
DESCRIBE TABLE <DB>.<SCHEMA>.traces;
```

**Goldsky:** (parquet sources in landing zone — single `parquet_raw` VARIANT column)
```sql
-- Verify tables exist
SHOW TABLES LIKE 'raw_<chain>%' IN LANDING_DATABASE.PROD_LANDING;
-- Inspect parquet structure (sample a row to see available keys)
SELECT parquet_raw FROM LANDING_DATABASE.PROD_LANDING.raw_<chain>_blocks_parquet LIMIT 1;
SELECT parquet_raw FROM LANDING_DATABASE.PROD_LANDING.raw_<chain>_transactions_parquet LIMIT 1;
SELECT parquet_raw FROM LANDING_DATABASE.PROD_LANDING.raw_<chain>_logs_parquet LIMIT 1;
SELECT parquet_raw FROM LANDING_DATABASE.PROD_LANDING.raw_<chain>_traces_parquet LIMIT 1;
```

**For all providers, also verify warehouse exists:**
```sql
SHOW WAREHOUSES LIKE 'NEXT_GEN%';
-- Or chain-specific: SHOW WAREHOUSES LIKE 'NEXTGEN_<CHAIN>%';
```

**Why this matters:**
- Snowflake error 002043 ("Object does not exist") is vague and doesn't tell you WHAT is missing
- Different chains may have different columns (e.g., BSC lacks `authorization_list` from EIP-7702)
- Goldsky parquet tables have a single VARIANT column — you must inspect the JSON keys, not DESCRIBE
- Warehouse names must match exactly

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

### Step 1.5.4: Document Schema Differences for Bronze Layer

**⚠️ IMPORTANT: Do NOT NULL-pad in RAW layer. NULL padding happens in Bronze.**

**In RAW layer:**
- Extract ONLY columns that exist in the source
- Include ALL columns from source (use DESCRIBE TABLE to verify)
- Include source audit columns (`inserted_timestamp`, `modified_timestamp`) if available

**Document differences for Bronze layer:**

Create a list of columns that exist in reference chain but NOT in target chain source:

```markdown
## Schema Differences: <chain> vs Reference (Ethereum)

### Missing from source (NULL-pad in Bronze):
- `blob_versioned_hashes` - EIP-4844 not supported
- `max_fee_per_blob_gas` - EIP-4844 not supported
- `authorization_list` - EIP-7702 not supported
- `requests_hash` - Prague upgrade not supported

### Extra columns in source (include in RAW):
- `l1_fee` - L2-specific column
- `l1_gas_used` - L2-specific column
- `source_hash` - OP-Stack specific
```

**In Bronze layer:**
- Add NULL-padded columns with comments explaining why
- Example:
```sql
-- EIP-4844 blob columns - NULL for Optimism (not supported on OP-Stack)
null::variant as blob_versioned_hashes,
null::float as max_fee_per_blob_gas,
```

**Goal:** RAW extracts source as-is; Bronze normalizes schema across chains.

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

**Research Sources and Citation Requirements:**

For each field, research in this priority order and **cite all sources with links**:

1. **Chain's official documentation** (highest priority) - Look for official docs, GitHub, or technical specifications
2. **CoinGecko** - https://www.coingecko.com/ - For token symbols, decimals, coingecko_ids
3. **Chainlist** - https://chainlist.org/ - For chain IDs, RPC endpoints, explorers
4. **DefiLlama** - https://defillama.com/ - For chain metadata and TVL info
5. **Block Explorer** - For on-chain verification and contract addresses
6. **Other sources** (specify with URL)

**Output format when documenting research:**
```
Field: <field_name>
Value: <value>
Source: [Source Name](URL)
```

**Example:**
```
Field: chain_id_number
Value: 56
Source: [BNB Chain Documentation](https://docs.bnbchain.org/docs/learn/intro)

Field: coingecko_id
Value: binancecoin
Source: [CoinGecko BNB](https://www.coingecko.com/en/coins/bnb)
```

This creates an audit trail for future reference and verification.

**For L2 chains only:**
- `settlement_chain_id` - Chain ID of settlement layer (e.g., `1` for Ethereum)
- `tech_stack` - Technology stack (e.g., `op-stack`, `zk-stack`, `arbitrum-nitro`)
- `da_layer` - Data availability layer (e.g., `ethereum`, `celestia`)

### Step 2.2: Build the Dimension Table

```bash
# Ensure environment is set up (see Step 0.1)
# Run from ~/dbt/nextgen_dbt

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

**Reference Document:** `nextgen_dbt/documentation/overview/MEDALLION_ARCHITECTURE.md`

| Layer | Purpose | Allowed | Forbidden |
|-------|---------|---------|-----------|
| **RAW** | Source extraction | Type casting, column listing, incremental filtering, audit timestamps | ❌ NULL padding, ❌ renames, ❌ LOWER(), ❌ transformations, ❌ computed columns |
| **BRONZE** | Transformations | ALL transforms, LOWER(), hex conversions, hashing, **NULL padding for missing columns** | Joins to data tables (except gold_chains_metadata) |
| **SILVER** | Enrichment | Joins for enrichment, UNION ALL, minimal transforms | Heavy transformations |
| **GOLD** | Production views | Thin SELECT from Silver, business flags | Heavy transforms, joins |

### RAW Layer - Detailed Rules

**⚠️ CRITICAL: RAW is a mirror of the source. It should extract ALL columns from source with NO modifications except type casting.**

**ALLOWED in RAW:**
- ✅ Explicit type casting (e.g., `column::number(38,0)`)
- ✅ Column listing (every source column must be listed)
- ✅ Incremental filtering (`build_date_cte_filter`)
- ✅ Test mode filtering (`test_mode_filter`)
- ✅ Adding audit timestamps (`ingested_at`, `updated_at`)
- ✅ Including source audit columns (`inserted_timestamp`, `modified_timestamp`)

**FORBIDDEN in RAW:**
- ❌ **NULL padding** - If source lacks a column, do NOT add `null::type as column_name`
- ❌ Column renames (e.g., `tx_hash as transaction_hash`)
- ❌ Address normalization (`LOWER()`)
- ❌ Unit conversions (e.g., Gwei to Wei)
- ❌ Computed columns (e.g., `block_timestamp::date as block_date`)
- ❌ Hash computations
- ❌ Joins to other tables

**Before writing any RAW model, verify the actual source schema:**

**Flipside:**
```sql
DESCRIBE TABLE <CHAIN>_FLIPSIDE.CORE.fact_blocks;
DESCRIBE TABLE <CHAIN>_FLIPSIDE.CORE.fact_transactions;
DESCRIBE TABLE <CHAIN>_FLIPSIDE.CORE.fact_event_logs;
DESCRIBE TABLE <CHAIN>_FLIPSIDE.CORE.fact_traces;
```

**Dune:** (check `<chain>_sources.yml` for actual database/schema)
```sql
DESCRIBE TABLE <DB>.<SCHEMA>.blocks;
DESCRIBE TABLE <DB>.<SCHEMA>.transactions;
DESCRIBE TABLE <DB>.<SCHEMA>.logs;
DESCRIBE TABLE <DB>.<SCHEMA>.traces;
```

**Goldsky:** (parquet sources — use SELECT to inspect the `parquet_raw` VARIANT column)
```sql
-- Goldsky tables have a single parquet_raw VARIANT column; inspect keys with:
SELECT DISTINCT key FROM (
    SELECT f.key FROM LANDING_DATABASE.PROD_LANDING.raw_<chain>_blocks_parquet, LATERAL FLATTEN(input => parquet_raw) f
) LIMIT 100;
-- Or simply sample a row:
SELECT parquet_raw FROM LANDING_DATABASE.PROD_LANDING.raw_<chain>_blocks_parquet LIMIT 1;
-- Repeat for: raw_<chain>_transactions_parquet, raw_<chain>_logs_parquet, raw_<chain>_traces_parquet
```


**NULL padding belongs in BRONZE, not RAW:**
```sql
-- WRONG (in RAW):
null::variant as blob_versioned_hashes,  -- DON'T DO THIS IN RAW

-- CORRECT (in BRONZE):
-- EIP-4844 blob columns - NULL for Optimism (not supported on OP-Stack)
null::variant as blob_versioned_hashes,
```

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
- **Override columns (events only):** Add `FALSE as has_override`, `NULL` for `override_event_type` and `override_decoded_log` (see Step 4.5.6 for full details including enrichment and synthetic patterns)

### Step 4.3: SILVER Layer

**Purpose:** Finalize VM-agnostic schema. Enrichment if needed.

**Key patterns:**
- Simple pass-through from Bronze (most cases)
- **Goldsky only**: Join events to transactions for tx addresses
- **Tack-in (UNION ALL):** Append rows that don't exist in the source — e.g., genesis balances, historical backfills, L1 bridge snapshots. These are complete synthetic rows created in Bronze and UNIONed here.
- **Enrichment (LEFT JOIN):** Attach pre-decoded or supplementary data to existing events — e.g., when the chain provides decoded transfer data in a separate source that would otherwise require UDF decoding. The override columns (`has_override`, `override_event_type`, `override_decoded_log`) are populated from the join.
- Schema MUST match reference chain exactly

**Deciding which pattern to use:** Survey the chain's data sources and legacy code. If data represents rows missing from the core source, use tack-in. If data enriches existing rows with information we'd otherwise compute ourselves, use enrichment. See Step 4.5.6 for override column implementation details.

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

### Step 4.5.6: Override Columns for Events (REQUIRED)

**Override columns enable pre-decoded or synthetic event data to bypass the UDF decoding step** in `fact_evm_decoded_events`. Two patterns exist: **Enrichment** (joining pre-decoded data to existing events) and **Synthetic Events** (appending new rows that don't exist in the source).

**IMPORTANT:** Override columns are **ONLY** added to events tables, NOT blocks, transactions, or traces.

#### The Three Override Columns

| Column | Type | Description |
|--------|------|-------------|
| `has_override` | BOOLEAN | `TRUE` if this event has pre-decoded data; `FALSE` otherwise (never NULL) |
| `override_event_type` | VARCHAR | Type identifier for the override (e.g., `'tip20_transfer'`, `'genesis_dai'`) |
| `override_decoded_log` | VARIANT | Flat JSON matching UDF output structure (e.g., `{from, to, value}` for Transfer) |

#### The Golden Rule: Flat JSON Matching UDF Output

`override_decoded_log` **must** use the same flat key structure the UDF would produce. For ERC-20/TIP-20 Transfer events:

```sql
-- CORRECT: Flat structure matching UDF output
object_construct(
    'from', '0xabc...',
    'to', '0xdef...',
    'value', '1000000'
)

-- WRONG: Nested structure (will break downstream)
object_construct(
    'event_name', 'Transfer',
    'decoded_flat', object_construct('from', ..., 'to', ..., 'value', ...)
)

-- WRONG: Non-standard keys (will break downstream)
object_construct('sender', ..., 'recipient', ..., 'amount', ...)
```

#### Two Override Patterns

| Aspect | Enrichment (Tempo TIP-20) | Synthetic Events (Optimism Genesis) |
|--------|---------------------------|-------------------------------------|
| **What it does** | Joins pre-decoded data to existing events | Creates NEW event rows that don't exist in source |
| **Where overrides are set** | Silver layer (LEFT JOIN) | Bronze layer (dedicated models) |
| **How rows enter Silver** | LEFT JOIN enrichment source to events | UNION ALL with regular events |
| **has_override source** | Computed from join match | Set to `TRUE` in Bronze genesis models |
| **Use case** | Chain has a separate pre-decoded data source | Historical events missing from source (genesis balances, airdrops) |
| **Reference** | `tempo/goldsky/silver/silver_tempo_events.sql` | `optimism/flipside/bronze/bronze_optimism_genesis_*.sql` |

#### Column Flow Through Medallion Layers

| Layer | has_override | override_event_type | override_decoded_log | Notes |
|-------|--------------|---------------------|---------------------|-------|
| **Bronze (regular events)** | `FALSE` | `NULL` | `NULL` | Placeholder — standardized to `FALSE` (not `NULL`) |
| **Bronze (synthetic events)** | `TRUE` | Set explicitly | Flat JSON | Only for chains with synthetic event models |
| **Silver** | Computed or pass-through | Computed or pass-through | Computed or pass-through | Enrichment happens here (if applicable) |
| **Gold** | Pass-through | Pass-through | Pass-through | Direct SELECT from Silver |

**Most chains:** Override columns remain `FALSE`/`NULL` throughout (no override source exists). The columns are placeholders for future use.

#### Implementation Patterns

##### Bronze Layer

**Regular events (ALL chains):**
```sql
-- Override columns - FALSE placeholder (standardized across all chains)
FALSE as has_override,
NULL::varchar as override_event_type,
NULL::variant as override_decoded_log,
```

**Synthetic events (e.g., Optimism genesis stablecoin balances):**
```sql
-- In bronze_optimism_genesis_dai_transfers.sql:
TRUE as has_override,
'genesis_dai' as override_event_type,
object_construct(
    'from', '0x0000000000000000000000000000000000000000',
    'to', to_address,
    'value', balance_raw
) as override_decoded_log,
```

##### Silver Layer

**Chains WITHOUT overrides (most chains):**
```sql
-- Pass through from Bronze (remain FALSE/NULL)
be.has_override,
be.override_event_type,
be.override_decoded_log,
```

**Enrichment pattern (e.g., Tempo TIP-20 — LEFT JOIN in Silver):**
```sql
-- LEFT JOIN to pre-decoded source
LEFT JOIN bronze_tip20 tip20
    ON e.transaction_hash = tip20.transaction_hash
    AND e.event_index = tip20.event_index

-- Override columns (simplified expressions — no CASE needed)
tip20.transaction_hash IS NOT NULL as has_override,
IFF(tip20.transaction_hash IS NOT NULL, 'tip20_transfer', NULL) as override_event_type,
tip20.override_decoded_log,
```

**Synthetic events pattern (e.g., Optimism genesis — UNION ALL in Silver):**
```sql
-- Regular events from Bronze
SELECT ... FROM bronze_optimism_events
WHERE ...

UNION ALL

-- Synthetic genesis events (only on --full-refresh)
SELECT ... FROM bronze_optimism_genesis_dai_transfers
-- has_override, override_event_type, override_decoded_log already set in Bronze
```

##### Gold Layer

**ALL chains (pass-through):**
```sql
se.has_override,
se.override_event_type,
se.override_decoded_log,
```

#### Hash Computation

**Use `source_row_hash` chaining, not JSON serialization.** Hashing `override_decoded_log::varchar` forces Snowflake to serialize the VARIANT to a string on every row — a performance tax. Instead, chain the upstream `source_row_hash`:

```sql
-- CORRECT: Hash chain (efficient — no JSON serialization)
md5(concat_ws('|',
    e.source_row_hash,
    coalesce(lower(t.to_address), ''),
    coalesce(lower(t.from_address), ''),
    coalesce(tip20.source_row_hash, '')  -- Chain upstream hash
)) as source_row_hash

-- AVOID: JSON serialization (expensive on large tables)
md5(concat_ws('|',
    ...,
    coalesce(override_decoded_log::varchar, '')
)) as source_row_hash
```

**Why this works:** If the override data changes, `tip20.source_row_hash` changes, which changes the Silver hash — change detection still works without serializing the VARIANT.

#### Schema.yml Documentation

**Bronze layer (regular events):**
```yaml
columns:
  - name: has_override
    description: "Boolean indicating if decoded/enriched data is available (FALSE placeholder in Bronze events)"
    data_type: boolean
  - name: override_event_type
    description: "Type identifier for the override (NULL placeholder in Bronze events)"
    data_type: varchar
  - name: override_decoded_log
    description: "JSON containing the decoded/enriched data (NULL placeholder in Bronze events)"
    data_type: variant
```

**Bronze layer (synthetic events):**
```yaml
columns:
  - name: has_override
    description: "Always TRUE — these are synthetic events with pre-decoded data"
    data_type: boolean
  - name: override_event_type
    description: "Type identifier (e.g., 'genesis_dai' for genesis DAI transfers)"
    data_type: varchar
  - name: override_decoded_log
    description: "Flat JSON with keys matching UDF output (e.g., {from, to, value} for Transfer)"
    data_type: variant
```

**Silver layer (with enrichment):**
```yaml
columns:
  - name: has_override
    description: "TRUE if decoded/enriched data is available from <enrichment_source>"
    data_type: boolean
  - name: override_event_type
    description: "Type identifier for the override (e.g., 'tip20_transfer' for TIP-20 transfers)"
    data_type: varchar
  - name: override_decoded_log
    description: "Flat JSON containing the decoded/enriched data from <enrichment_source>"
    data_type: variant
```

**Gold layer:**
```yaml
columns:
  - name: has_override
    description: "Boolean indicating if decoded/enriched data is available"
    data_type: boolean
  - name: override_event_type
    description: "Type identifier for the override"
    data_type: varchar
  - name: override_decoded_log
    description: "Flat JSON containing the decoded/enriched data"
    data_type: variant
```

#### Reference Implementations

- **Without overrides:** `nextgen_dbt/models/chains/evm/ethereum/flipside/` (override columns are FALSE/NULL placeholders)
- **Enrichment pattern:** `nextgen_dbt/models/chains/evm/tempo/goldsky/` (TIP-20 transfers joined in Silver)
- **Synthetic events pattern:** `nextgen_dbt/models/chains/evm/optimism/flipside/` (genesis stablecoin balances appended in Silver)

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
# Ensure environment is set up (see Step 0.1)
# Run from ~/dbt/nextgen_dbt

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

### Step 7.5.5: Verify Protocol Codes Exist in protocols_seed.csv (CRITICAL!)

**Every `protocol_code` used in protocol_contracts_seed.csv must exist in protocols_seed.csv.**

**Before adding contracts, check if the protocol exists:**

```bash
# Get all unique protocol_codes you plan to add
# For each protocol_code, check if it exists:
grep "^<protocol_code>," nextgen_dbt/models/dimensions/protocols/seeds/protocols_seed.csv
```

**If the protocol does NOT exist, you must add it:**

1. **Research the protocol using web search:**
   - Official website
   - CoinGecko ID (for tokens)
   - DefiLlama protocol ID
   - X/Twitter handle
   - GitHub repository
   - Protocol type and category

2. **Add to protocols_seed.csv with these required fields:**

| Field | Description | Example |
|-------|-------------|---------|
| `protocol_code` | Lowercase snake_case identifier | `abracadabra` |
| `protocol_name` | Display name | `Abracadabra Money` |
| `protocol_name_clean` | Snake_case clean name | `abracadabra_money` |
| `aliases` | JSON array of alternative names | `["Abracadabra", "MIM", "SPELL"]` |
| `protocol_type` | Type of protocol | `defi_app`, `token`, `infrastructure` |
| `category_code` | Category | `defi`, `stablecoin`, `bridge`, `asset_management` |
| `subcategory_code` | Subcategory | `lending`, `dex`, `tokenized_treasury` |
| `coingecko_id` | CoinGecko identifier | `spell-token` |
| `is_visible` | Visibility flag | `TRUE` |
| `token_symbol` | Token symbol if applicable | `spell` |
| `description` | Brief description | `Omnichain DeFi lending platform...` |
| `website_url` | Official website | `https://abracadabra.money/` |
| `x_handle` | X/Twitter handle | `https://x.com/MaboroshiHeroes` |
| `source_system` | Source identifier | `<chain>_migration` |
| `updated_by` | Your identifier | `<chain>_migration` |

**Example protocol entry:**

```csv
abracadabra,Abracadabra Money,abracadabra_money,"[""Abracadabra Money"", ""MIM"", ""SPELL""]",defi_app,defi,lending,spell-token,,,TRUE,spell,,"Omnichain DeFi lending platform that uses interest-bearing tokens as collateral to mint Magic Internet Money (MIM).",https://abracadabra.money/,,https://x.com/MaboroshiHeroes,,,,,avalanche_migration,"{""external_ids"": {""coingecko"": ""spell-token"", ""defillama"": ""abracadabra""}}",avalanche_migration
```

**Common protocol types by contract category:**

| Contract Type | Likely Protocol Type | Example |
|---------------|---------------------|---------|
| Stablecoin token | `token` or `defi_app` | Circle (USDC), Tether (USDT) |
| Wrapped native | `token` | WETH, WAVAX |
| Bridge | `infrastructure` | Ava Labs, Wormhole |
| Tokenized treasury | `defi_app` | VanEck, WisdomTree |
| DeFi protocol | `defi_app` | Abracadabra, Avant |
| Meme token | `token` | Mu Inu |

**For unknown/unidentified protocols:**

If you cannot identify the protocol behind a contract:
1. Add `unknown` as the protocol_code
2. Use `Unknown Protocol` as the name
3. Set `is_visible=FALSE`
4. Add a description explaining it's a placeholder

**Rebuild protocols dimension after adding:**

```bash
# Ensure environment is set up (see Step 0.1)
# Run from ~/dbt/nextgen_dbt

# Reload seed
dbt seed --select protocols_seed --full-refresh

# Rebuild dimension
dbt run --select +gold_protocols_metadata --full-refresh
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
# Ensure environment is set up (see Step 0.1)
# Run from ~/dbt/nextgen_dbt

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
- Link to migration report: `documentation/migration_reports/<chain>_migration_report.md`

**Note:** The full migration report is created in Phase 11. Update the PR description to link to it.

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

## Quick Reference: Common Commands

### Environment Setup
```bash
# Initial setup (run once)
cd ~/dbt
source syncenv  # Answer 'y' to drop dev schema for clean start
cd nextgen_dbt

# For subsequent sessions
cd ~/dbt/nextgen_dbt && source syncenv  # Answer 'n' to keep dev schema
```

### Model Development
```bash
# Compile only (syntax check)
dbt compile -s models/chains/evm/<chain>/

# Build specific layer (runs models + tests)
dbt build -s models/chains/evm/<chain>/raw/* --vars '{"test_mode": true}'
dbt build -s models/chains/evm/<chain>/bronze/* --vars '{"test_mode": true}'
dbt build -s models/chains/evm/<chain>/silver/* --vars '{"test_mode": true}'
dbt build -s models/chains/evm/<chain>/gold/* --vars '{"test_mode": true}'

# Build entire chain (1-day test mode)
dbt build -s models/chains/evm/<chain>/ --vars '{"test_mode": true}'

# Run without tests
dbt run -s models/chains/evm/<chain>/ --vars '{"test_mode": true}'
```

### Testing
```bash
# Pipeline tests (run with dbt build or separately)
dbt test -s models/chains/evm/<chain>/

# Legacy comparison tests (explicit)
dbt test -s gold_<chain>_blocks --vars '{"run_legacy_comparison": true}'
dbt test -s gold_<chain>_transactions --vars '{"run_legacy_comparison": true}'
dbt test -s gold_<chain>_events --vars '{"run_legacy_comparison": true}'
dbt test -s gold_<chain>_traces --vars '{"run_legacy_comparison": true}'

# All legacy tests at once
dbt test -s tag:legacy_comparison --select models/chains/evm/<chain>/ --vars '{"run_legacy_comparison": true}'

# Custom lookback window
dbt test -s gold_<chain>_blocks --vars '{"run_legacy_comparison": true, "lookback_days": 7}'
```

### Production Deployment
```bash
# Full refresh (all historical data)
dbt run -s models/chains/evm/<chain>/ --full-refresh

# Incremental run (new data only)
dbt run -s models/chains/evm/<chain>/

# Build unified layer (after chain is complete)
dbt run -s chains.evm.all
```

### Dimension Tables
```bash
# Load seeds
dbt seed --select chains_seed protocol_contracts_seed protocols_seed

# Build dimension tables
dbt run --select +gold_chains_metadata
dbt run --select +gold_protocol_contracts
dbt run --select +gold_protocols_metadata
```

### Debugging
```bash
# List models in selection
dbt ls -s models/chains/evm/<chain>/ --resource-type model

# Show model dependencies
dbt ls -s +gold_<chain>_transactions

# Verify environment
dbt debug

# Check Snowflake connection
snowsql -q "SELECT CURRENT_USER(), CURRENT_ROLE(), CURRENT_WAREHOUSE();"
```

### Useful Flags
- `--vars '{"test_mode": true}'` - Limit to 1-day window for testing
- `--full-refresh` - Rebuild table from scratch (ignore incremental logic)
- `-s` or `--select` - Select models to run
- `--exclude` - Exclude models from run
- `--selector` - Use selector from selectors.yml

---

## Common Pitfalls

1. **Don't forget to add chain to chains_seed.csv first**
2. **Don't transform data in RAW layer** - keep AS-IS
3. **❌ Don't NULL-pad in RAW layer** - If source lacks a column, omit it from RAW. NULL padding happens in BRONZE. This is a common mistake!
4. **Always run DESCRIBE TABLE before writing RAW** - Know the actual source schema before coding
5. **Don't skip address normalization** - ALL addresses must be `LOWER()` in Bronze
6. **Don't include immutable fields in hash** - only hash mutable columns
7. **Don't forget test mode filtering** - add to RAW and GOLD layers
8. **Match schema exactly** - UNION ALL requires identical column order and types
9. **Don't assume schema parity across chains** - Ethereum has Beacon Chain and EIP-4844 columns that other chains lack. Use Step 1.4 to verify schema BEFORE writing code.
10. **Snowflake error 002043 is vague** - It doesn't tell you what's missing. Check warehouse FIRST, then run DESCRIBE TABLE queries to diagnose.
11. **Use existing warehouses** - Don't use placeholder warehouse names. Use `NEXT_GEN_XL` or check `SHOW WAREHOUSES` for available options.
12. **Don't skip schema.yml files** - Every layer needs a schema.yml with model definitions, column descriptions, and tests. Copy from reference implementation and adapt.
13. **Include source audit columns in RAW** - If source has `inserted_timestamp`/`modified_timestamp`, include them in RAW.
14. **Override columns are events-only** - Don't add `has_override`, `override_event_type`, `override_decoded_log` to blocks, transactions, or traces tables. These columns are exclusively for events.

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

## Phase 9: Testing and Validation

### Overview: Two Types of Tests

NextGen DBT uses two complementary testing strategies:

1. **Pipeline Tests** (Data Flow Validation) - Run automatically with `dbt build`
2. **Legacy Comparison Tests** (Data Quality Validation) - Run explicitly on demand

### Step 9.1: Pipeline Tests (Automatic Data Flow Validation)

**What they do:** Validate that data flows correctly through RAW → BRONZE → SILVER → GOLD layers.

**Tests included:**
- `dbt_utils.equal_rowcount` - Verify row counts match between layers
- `timestamp_range_match` - Ensure timestamp boundaries are consistent
- `relationships` - Validate foreign keys exist in upstream tables
- `dbt_utils.unique_combination_of_columns` - Check uniqueness constraints
- `not_null` - Verify required columns have no nulls

**How to run:**
```bash
# Pipeline tests run automatically with dbt build
cd ~/dbt/nextgen_dbt && source syncenv
dbt build -s models/chains/evm/<chain>/ --vars '{"test_mode": true}'
```

This single command:
- Builds all models (RAW → BRONZE → SILVER → GOLD)
- Runs all pipeline tests automatically
- Stops if any test fails

**Example pipeline test configuration (in schema.yml):**
```yaml
models:
  - name: bronze_<chain>_transactions
    tests:
      # Row count should match raw layer
      - dbt_utils.equal_rowcount:
          compare_model: ref('raw_<chain>_transactions')

      # Timestamp ranges should match
      - timestamp_range_match:
          compare_model: ref('raw_<chain>_transactions')
          timestamp_column: block_timestamp

      # Foreign key to bronze blocks
      - relationships:
          to: ref('bronze_<chain>_blocks')
          field: block_number

    columns:
      - name: transaction_hash
        tests:
          - not_null
          - unique
```

### Step 9.2: Legacy Comparison Tests (Manual Data Quality Validation)

**What they do:** Compare Gold layer data against legacy `fact_*` tables in `PC_DBT_DB.PROD` to ensure nextgen produces identical results.

**IMPORTANT:**
- **For NEW CHAINS** (no legacy tables): Skip this section entirely. Legacy comparison tests are only for migrations.
- **For MIGRATING chains**: Use these tests to validate that nextgen matches legacy output.

**Key parameters in schema.yml:**

| Parameter | Purpose | Example |
|-----------|---------|---------|
| `legacy_table` | Legacy table name | `fact_plasma_blocks` |
| `unique_key` | Join key(s) | `[block_number]` or `[transaction_hash, event_index]` |
| `include_columns` | Columns to compare | `[miner, block_hash, gas_used]` |
| `column_mappings` | Map new→legacy names (if different) | `{miner: builder, block_hash: hash}` |
| `aggregate_columns` | Columns for daily SUM comparison | `[tx_count, gas_used]` |
| `numeric_columns` | Strict numeric comparison | `[gas_used, size]` |
| `timestamp_columns` | Exact timestamp comparison | `[block_timestamp]` |
| `join_override` | Custom join SQL (for complex keys) | See traces example |

**Example configuration:**
```yaml
models:
  - name: gold_<chain>_transactions
    tests:
      - compare_to_legacy:
          tags: ['legacy_comparison']
          config:
            enabled: "{{ var('run_legacy_comparison', false) }}"
          legacy_table: fact_<chain>_transactions
          unique_key: [transaction_hash]
          include_columns: [gas_used, input_data, from_address, to_address, block_timestamp]
          column_mappings:
            gas_used: receipt_gas_used
            input_data: input
          aggregate_columns: [gas_used]
          numeric_columns: [gas_used]
          timestamp_columns: [block_timestamp]
```

**How to run:**
```bash
# Legacy tests are DISABLED by default
# Must explicitly enable with --vars

# Run for specific model
dbt test -s gold_<chain>_blocks --vars '{"run_legacy_comparison": true}'

# Run all legacy tests for chain
dbt test -s tag:legacy_comparison --select models/chains/evm/<chain>/ --vars '{"run_legacy_comparison": true}'

# Run with custom lookback (default: 3 days)
dbt test -s gold_<chain>_blocks --vars '{"run_legacy_comparison": true, "lookback_days": 7}'

# Full table scan (no lookback limit)
dbt test -s gold_<chain>_blocks --vars '{"run_legacy_comparison": true, "lookback_days": 0}'
```

**Note:** Legacy tests are NOT triggered by `dbt build` - they must be run explicitly.

### Step 9.3: Complete Testing Workflow

**For NEW CHAINS (no legacy tables):**
```bash
cd ~/dbt/nextgen_dbt && source syncenv

# 1. Compile check (syntax validation)
dbt compile -s models/chains/evm/<chain>/

# 2. Build with pipeline tests (1-day test mode)
dbt build -s models/chains/evm/<chain>/ --vars '{"test_mode": true}'

# 3. If successful, full refresh for production data
dbt run -s models/chains/evm/<chain>/ --full-refresh
```

**For MIGRATING chains (legacy tables exist):**
```bash
cd ~/dbt/nextgen_dbt && source syncenv

# 1. Compile check
dbt compile -s models/chains/evm/<chain>/

# 2. Build with pipeline tests
dbt build -s models/chains/evm/<chain>/ --vars '{"test_mode": true}'

# 3. Run legacy comparison tests (3-day lookback)
dbt test -s gold_<chain>_blocks --vars '{"run_legacy_comparison": true}'
dbt test -s gold_<chain>_transactions --vars '{"run_legacy_comparison": true}'
dbt test -s gold_<chain>_events --vars '{"run_legacy_comparison": true}'
dbt test -s gold_<chain>_traces --vars '{"run_legacy_comparison": true}'  # if applicable

# 4. If all tests pass, full refresh
dbt run -s models/chains/evm/<chain>/ --full-refresh
```

### Step 9.4: Test Configuration Best Practices

**In schema.yml files:**

1. **RAW layer tests:**
   - `unique_combination_of_columns` on primary keys
   - `not_null` on critical columns
   - No legacy comparison (raw is source data)

2. **BRONZE layer tests:**
   - `equal_rowcount` vs raw
   - `timestamp_range_match` vs raw
   - `relationships` to raw tables
   - No legacy comparison (bronze is transformed data)

3. **SILVER layer tests:**
   - `equal_rowcount` vs bronze (unless UNIONs are added)
   - `timestamp_range_match` vs bronze
   - `relationships` to upstream tables (events → transactions, traces → transactions)
   - No legacy comparison (silver may have enrichment)

4. **GOLD layer tests:**
   - `equal_rowcount` vs silver/bronze (depending on chain)
   - `compare_to_legacy` (ONLY if migrating from legacy)
   - Business logic validation tests

**Reference implementations:**
- **Flipside**: `nextgen_dbt/models/chains/evm/ethereum/flipside/schema.yml`
- **Dune**: `nextgen_dbt/models/chains/evm/kaia/dune/schema.yml`
- **Goldsky**: `nextgen_dbt/models/chains/evm/plasma/goldsky/schema.yml`

**Full documentation:** See `nextgen_dbt/documentation/overview/MACROS.md` Section 7 for complete `compare_to_legacy` parameter reference.

---

## Phase 10: Specialty Model Inventory & Tracking (Post-Core)

**⚠️ NEW CHAINS:** This phase is only for chains being migrated from legacy code. If this is a brand new chain with no legacy tables, skip this entire phase.

**For MIGRATING chains:** After completing core model migration, inventory ALL remaining legacy models for visibility and future migration planning.

**Important distinction:**
- **Tack-in files** (Step 1.3.5): Data that completes core datasets (genesis transactions, backfills) → migrated WITH core models
- **Specialty models** (this phase): Analytical models built ON TOP of core data (stablecoin transfers, bridge flows) → migrated SEPARATELY

### Step 10.1: Inventory All Legacy Models

List all files in the legacy folder that were NOT migrated:

```bash
ls -la models/staging/<chain>/
```

Categorize into specialty model types:

| Category | File Patterns | Nextgen Dependency | Migration Notes |
|----------|--------------|-------------------|-----------------|
| **Stablecoin** | `*_stablecoin_transfers.sql`, `*_stablecoin_contracts.sql`, `*_stablecoin_metrics_*.sql`, `*_stablecoin_balances.sql`, `*_premint_addresses.sql` | `gold_protocol_contracts` | Separate stablecoin workflow |
| **Bridge** | `*_bridge_transfers.sql`, `*_bridge_flows.sql`, `*_bridge_*.sql` | Bridge addresses in seed | Separate bridge workflow |
| **P2P Transfers** | `*_p2p_*.sql` | Stablecoin + token models | Depends on transfer models |
| **Token Transfers** | `*_token_transfers.sql`, `*_token_unlocks_*.sql` | `gold_protocol_contracts` | Generic ERC20 logic |
| **Balances** | `*_address_balances*.sql`, `*_daily_balances.sql`, `*_current_balances.sql` | Token transfers | Separate balances workflow |
| **Staking/Validators** | `*_amount_staked_*.sql`, `*_validator_rewards_*.sql` | Chain-specific | May not have nextgen equivalent |
| **Supply/Issuance** | `*_issuance_*.sql`, `*_circulating_supply_*.sql` | Chain-specific | May integrate with chain metadata |
| **DEX/DeFi** | `*_dex_volumes.sql`, `*_nft_trading_*.sql` | Protocol-specific | Separate DeFi workflow |
| **Dimensions** | `dim_<chain>_*.sql` | Various | May migrate to nextgen dimensions |
| **Tests** | `_test_*.yml` | Model migration | Update after models migrate |

### Step 10.2: Stablecoin Model Migration Checklist

If the chain has stablecoin models (`*_stablecoin_*.sql`):

- [ ] All stablecoin contract addresses added to `protocol_contracts_seed.csv` (Phase 7)
- [ ] Premint/treasury addresses added to `protocol_contracts_seed.csv`
- [ ] `dbt seed --select protocol_contracts_seed --full-refresh` run
- [ ] `dbt run --select +gold_protocol_contracts` run
- [ ] Verify: `SELECT * FROM GOLD.PROTOCOL_CONTRACTS.protocol_contracts WHERE chain = '<chain>' AND asset_class = 'stablecoin';`

**Then use the stablecoin migration workflow** (separate skill/documentation).

### Step 10.3: Bridge Model Migration Checklist

If the chain has bridge models (`*_bridge_*.sql`):

- [ ] All bridge contract addresses added to `protocol_contracts_seed.csv` (Phase 7)
- [ ] Bridge direction (inbound/outbound/bidirectional) documented
- [ ] Destination chain identified
- [ ] `protocol_contracts_seed.csv` includes `destination_chain`, `destination_vm_type`, `bridge_direction`

### Step 10.4: Document Unmigrated Models

Create a tracking issue or document for models NOT migrated:

```markdown
## Unmigrated Legacy Models for <chain>

### Stablecoin (requires stablecoin workflow):
- fact_<chain>_stablecoin_transfers.sql
- fact_<chain>_stablecoin_metrics_*.sql

### Bridge (requires bridge workflow):
- fact_<chain>_bridge_transfers.sql

### Chain-Specific (no nextgen equivalent yet):
- fact_<chain>_amount_staked_silver.sql
- fact_<chain>_validator_rewards_silver.sql

### Low Priority / Deprecated:
- dim_<chain>_bots.sql (may be replaced by labeling system)
```

### Step 10.5: Summary Checklist

Before considering the migration "complete":

**Core Pipeline:**
- [ ] Tack-in files identified (Step 1.3.5) - or confirmed chain is "pure"
- [ ] Core models migrated (blocks, transactions, events, traces)
- [ ] Tack-in files migrated and UNIONed in Silver layer (if applicable)
- [ ] All layers build successfully with `--vars '{"test_mode": true}'`
- [ ] Schema compatible with unified layer (UNION ALL test passes)

**Configuration:**
- [ ] Chain added to `chains_seed.csv` and `dbt_project.yml`
- [ ] Contract addresses extracted and added to `protocol_contracts_seed.csv`

**Documentation:**
- [ ] Specialty models inventoried (this phase)
- [ ] Tracking document created for unmigrated specialty models
- [ ] Migration report created (Phase 11)
- [ ] PR created with migration summary

### Step 10.6: Request Tracking Document

At the end of the migration, ask:

> "Would you like me to create a tracking document for <chain>'s unmigrated specialty models?"

The tracking document should list all specialty models from Step 10.1 with their dependencies and migration status.

---

## Phase 11: Publish Migration Summary Report

**At the end of every migration, create a summary report documenting the work completed.**

### Step 11.1: Create Migration Report

**Save migration reports to:** `nextgen_dbt/documentation/migration_reports/`

**Filename format:** `<chain>_migration_report.md`

**Example:** `nextgen_dbt/documentation/migration_reports/avalanche_migration_report.md`

### Step 11.2: Migration Report Template

```markdown
# Chain Migration Report: <CHAIN>

## Summary
- **Chain:** <chain_name>
- **Provider:** Flipside / Dune / Goldsky
- **Migration Date:** YYYY-MM-DD
- **Migrated By:** @username
- **PR:** #<number>

## Migration Scope

### Core Models Migrated
| Layer | Models |
|-------|--------|
| RAW | raw_<chain>_blocks, raw_<chain>_transactions, raw_<chain>_events, raw_<chain>_traces |
| Bronze | bronze_<chain>_blocks, bronze_<chain>_transactions, bronze_<chain>_events, bronze_<chain>_traces |
| Silver | silver_<chain>_* (enabled/deprecated) |
| Gold | gold_<chain>_blocks, gold_<chain>_transactions, gold_<chain>_events, gold_<chain>_traces |

### Tack-In Files
- [ ] None needed (chain is "pure")
- [ ] Genesis transactions: <filename>
- [ ] Backfills: <filename>
- [ ] Other: <filename>

## Configuration Changes

### chains_seed.csv
- Added entry for `<chain>` with chain_id `<id>`

### dbt_project.yml
- Added `<chain>` to `evm_chains` variable

### protocol_contracts_seed.csv
- Added <N> contracts:
  - <N> stablecoins (USDC, USDT, DAI, etc.)
  - <N> wrapped tokens (W<NATIVE>)
  - <N> bridge addresses
  - <N> treasury addresses

### protocols_seed.csv
- Added <N> new protocols: <list>

## Schema Notes

### NULL-Padded Columns (not available in source)
- `blob_gas_used`, `excess_blob_gas` - EIP-4844 not supported
- `parent_beacon_block_root`, `withdrawals*` - No Beacon Chain
- `authorization_list` - EIP-7702 not supported
- <other chain-specific notes>

### Provider-Specific Transformations
- Gas price: Converted from Gwei to Wei (* 1e9)
- Addresses: Normalized to lowercase
- <other transformations>

## Validation Results

**Validation Report:** `documentation/migration_validation_reports/<chain>_migration_validation_report.md`

| Check | Status |
|-------|--------|
| All layers build | ✅ |
| UNION ALL compatible | ✅ |
| Row counts reasonable | ✅ |
| Protocol codes verified | ✅ |

## Unmigrated Specialty Models

The following models exist in legacy but are NOT part of this migration:

### High Priority (stablecoin/bridge workflows)
- fact_<chain>_stablecoin_transfers.sql
- fact_<chain>_bridge_transfers.sql

### Medium Priority
- fact_<chain>_token_transfers.sql
- fact_<chain>_address_balances.sql

### Low Priority / Chain-Specific
- fact_<chain>_validator_rewards_silver.sql
- dim_<chain>_*.sql

## Post-Merge Commands

```bash
# After merging, run from ~/dbt/nextgen_dbt:

# Load seeds
dbt seed --select chains_seed protocol_contracts_seed protocols_seed

# Build dimension tables
dbt run --select +gold_chains_metadata +gold_protocol_contracts +gold_protocols_metadata

# Build chain models (full refresh for initial load)
dbt run --select chains.evm.<chain> --full-refresh

# Build unified layer
dbt run --select chains.evm.all
```

## Notes

<Any additional notes, gotchas, or context for future reference>
```

### Step 11.3: Publish Report

1. Create the report file at `nextgen_dbt/documentation/migration_reports/<chain>_migration_report.md`
2. Fill in all sections based on the migration work completed
3. Include the report in the PR description or link to it

### Step 11.4: Final Migration Checklist

Before closing the migration:

- [ ] Migration report created at `documentation/migration_reports/<chain>_migration_report.md`
- [ ] Validation report created at `documentation/migration_validation_reports/<chain>_migration_validation_report.md`
- [ ] PR created with summary and post-merge commands
- [ ] All protocol_codes verified in protocols_seed.csv
