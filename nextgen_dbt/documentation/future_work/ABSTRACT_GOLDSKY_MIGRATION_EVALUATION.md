# Abstract Goldsky Migration Evaluation

## Overview

This document provides a comprehensive evaluation of the work required to migrate Abstract from the legacy macro-based architecture to the NextGen DBT layered architecture (RAW → BRONZE → SILVER → GOLD → Unified → CORE).

**Chain Details**:
- **Chain**: Abstract
- **Data Provider**: Goldsky (parquet files)
- **VM Type**: EVM
- **Current Implementation**: Legacy macro-based (`fact_abstract_*` models)
- **Target Implementation**: NextGen layered architecture

**Available Data Sources**:
- ✅ **Transactions**: `raw_abstract_transactions_parquet` (~152M rows)
- ✅ **Events/Logs**: `raw_abstract_logs_parquet` (~1B rows)
- ✅ **Blocks**: `raw_abstract_blocks_parquet` (available)
- ❌ **Traces**: `raw_abstract_traces_parquet` (NOT AVAILABLE - does not exist)

**Migration Scope**: This migration will implement **transactions, blocks, and events/logs** layers. Traces layer will be **skipped** as the source table does not exist.

---

## Current Legacy Implementation

### Existing Legacy Models

Abstract currently has 4 primary legacy models:

1. **`fact_abstract_events.sql`**
   - Uses macro: `{{ clean_goldsky_events_v2('abstract') }}`
   - Unique key: `["transaction_hash", "event_index"]`
   - Source: `PROD_LANDING.raw_abstract_logs_parquet`

2. **`fact_abstract_token_transfers.sql`**
   - Uses macro: `{{ token_transfer_events("abstract") }}`
   - Unique key: `["transaction_hash", "event_index"]`
   - Depends on: `fact_abstract_events`

3. **`fact_abstract_transactions.sql`**
   - **CRITICAL**: Already uses inline SQL (not macro-based)
   - Directly queries: `PROD_LANDING.raw_abstract_transactions_parquet`
   - Unique key: `["transaction_hash"]`
   - **Contains full parquet extraction logic** (good reference for RAW layer)

4. **`fact_abstract_decoded_events.sql`**
   - Uses macro: `{{ decode_artemis_events('abstract') }}`
   - Unique key: `["transaction_hash", "event_index"]`
   - Depends on: `fact_abstract_events`, `dim_events_silver`

### Legacy Macros Used by Abstract

#### Goldsky-Specific Macros

1. **`clean_goldsky_events_v2.sql`**
   - Parses parquet logs data
   - Extracts: block_number, block_timestamp, transaction_hash, log_index → event_index
   - Creates `topic_data` by concatenating topics[1:3]
   - Handles: contract_address vs address column variance
   - 3-day incremental lookback
   - Deduplicates by `(transaction_hash, event_index)`

2. **`clean_goldsky_transactions.sql`**
   - Parses parquet transaction data (not currently used by Abstract, but available)
   - Handles: gas, gas_price, value casting with try_cast + coalesce to 0
   - Receipt fields: cumulative_gas_used, effective_gas_price, gas_used, status
   - L2-specific fields: receipt_l1_fee, receipt_l1_gas_used, receipt_l1_gas_price, etc.

3. **`clean_goldsky_traces.sql`**
   - Parses parquet traces data
   - Not currently used by Abstract (no fact_abstract_traces exists)
   - Will be needed for native token transfers

4. **`clean_goldsky_evm_native_token_transfers.sql`**
   - Extracts native transfers from traces + gas fees from transactions
   - Uses `fact_{chain}_traces` and `fact_{chain}_transactions`
   - Joins to pricing via `dim_chain_id_mapping`
   - Has chain-specific conditionals (celo: fee_currency filter)
   - Has special pricing rules (ethereum genesis, plasma special dates)

#### General Macros

5. **`decode_artemis_events.sql`**
   - Depends on: `fact_{chain}_events`
   - Joins to: `dim_events_silver` (external dependency, not in dbt lineage)
   - Uses UDF: `pc_dbt_db.prod.decode_evm_event_log_v5`
   - Decodes event logs into structured data

### Chain-Specific Conditionals in Legacy Macros

After reviewing the legacy macros, Abstract has **minimal chain-specific logic**:

1. **No Abstract-specific conditionals found** in:
   - `clean_goldsky_events_v2.sql`
   - `clean_goldsky_transactions.sql`
   - `clean_goldsky_traces.sql`
   - `decode_artemis_events.sql`

2. **Abstract does NOT appear** in:
   - `clean_goldsky_evm_native_token_transfers.sql` (no special fee_currency handling like celo)
   - `agg_chain_stablecoin_transfers.sql` (no stablecoin-specific mint/burn logic)
   - Address balance macros (no exclusions)

**Conclusion**: Abstract appears to be a "standard" EVM chain with no special business logic requirements. Migration should be straightforward.

---

## Reference Implementations

### Ethereum (Flipside Provider)

**Path**: `nextgen_dbt/models/chains/evm/ethereum/flipside/`

**Key Patterns**:
- **RAW**: Explicit column selection from Flipside source, type casting, 5-day lookback
- **BRONZE**: Address normalization (LOWER), row hashing, chain metadata injection, 3-day lookback
- **SILVER**: VM-agnostic schema, genesis transaction UNION, tx_succeeded boolean conversion
- **GOLD**: Business logic flags (is_gas_fee, is_native_transfer_from_tx), test mode support

**Data Format**:
- Addresses: Mixed case → normalized to lowercase in Bronze
- Values: String representations (wei) → kept as VARCHAR
- Timestamps: Already in timestamp_ntz format
- Topics: Individual columns (topic_0, topic_1, topic_2, topic_3) + topics VARIANT array

### Kaia (Dune Provider)

**Path**: `nextgen_dbt/models/chains/evm/kaia/dune/`

**Key Patterns**:
- **RAW**: Explicit column selection from Dune source, quoted reserved keywords ("FROM", "TO"), 5-day lookback
- **BRONZE**: Timezone conversion (LA → UTC), hex to numeric conversion, transaction type parsing, 3-day lookback
- **SILVER**: Minimal transformations, tx addresses already in events (Dune simplification)
- **GOLD**: Simple pass-through with test mode filtering

**Data Format**:
- Addresses: Uppercase with _HEX suffix → normalized to lowercase in Bronze
- Values: Hex strings (VALUE_BINARY) → converted to numeric strings in Bronze
- Gas prices: Already in Wei (no conversion needed)
- Timestamps: BLOCK_TIME → timezone conversion to UTC
- Transaction types: String ('TxTypeLegacyTransaction') → numeric (0, 1, 2)

**Dune Simplifications**:
- BLOCK_DATE provided directly in logs
- TX_FROM_HEX and TX_TO_HEX provided directly in logs (no join needed)
- Consistent schema across chains

---

## Goldsky Data Format Characteristics

Based on `fact_abstract_transactions.sql` and Goldsky macros:

### Data Source
- **Format**: Parquet files in `PROD_LANDING` database
- **Tables**:
  - `raw_abstract_transactions_parquet` ✅ **CONFIRMED** (~152M rows)
  - `raw_abstract_logs_parquet` ✅ **CONFIRMED** (~1B rows)
  - `raw_abstract_blocks_parquet` ✅ **CONFIRMED** (available)
  - `raw_abstract_traces_parquet` ❌ **NOT AVAILABLE** (does not exist)

### Data Structure

#### Parquet Column Access Pattern
```sql
parquet_raw:column_name::type
```

#### Transactions
- **Hash/IDs**: `transaction_hash`, `block_hash`, `nonce` (string)
- **Indexes**: `block_number`, `transaction_index` (integer)
- **Addresses**: `from_address`, `to_address` (string, likely lowercase already)
- **Values**: `value`, `gas_price` (string, need try_cast to integer, coalesce to 0)
- **Gas fields**: `gas`, `max_fee_per_gas`, `max_priority_fee_per_gas` (string, need casting)
- **Receipt fields**: `receipt_cumulative_gas_used`, `receipt_gas_used`, `receipt_effective_gas_price` (string, need casting)
- **L2 fields**: `receipt_l1_fee`, `receipt_l1_gas_used`, `receipt_l1_gas_price`, `receipt_l1_fee_scalar` (string, need casting)
- **Blob fields**: `max_fee_per_blob_gas`, `blob_versioned_hashes` (for EIP-4844)
- **Status**: `receipt_status` (string, likely '0' or '1')
- **Timestamp**: `block_timestamp` (timestamp_ntz)

#### Events/Logs
- **Identifiers**: `transaction_hash`, `block_hash` (string)
- **Indexes**: `block_number`, `transaction_index`, `log_index` (integer, map to event_index)
- **Addresses**: `contract_address` OR `address` (string, provider-dependent variance)
- **Topics**: `topics` (comma-separated string) → split into array
- **Data**: `data` (string, hex encoded)
- **Timestamp**: `block_timestamp` (timestamp_ntz)

#### Traces (Expected)
- **Identifiers**: `transaction_hash`, `block_hash`, `trace_id` (string)
- **Indexes**: `block_number`, `transaction_index` (integer)
- **Addresses**: `from_address`, `to_address` (string)
- **Value**: `value` (string)
- **Type fields**: `trace_type`, `call_type`, `reward_type` (string)
- **Gas fields**: `gas`, `gas_used` (string)
- **Trace hierarchy**: `trace_address` (string, JSON array like "[0,1]"), `subtraces` (string)
- **Status**: `status` (number, 0 or 1), `error` (string)
- **Timestamp**: `block_timestamp` (timestamp)

### Key Data Format Differences vs Flipside/Dune

1. **Parquet Access Pattern**:
   - Flipside/Dune: Direct column access
   - Goldsky: `parquet_raw:column_name::type` syntax

2. **Type Casting Requirements**:
   - Many numeric fields are strings and need `try_cast()` with `coalesce(, 0)` for safety
   - Example: `coalesce(try_cast(parquet_raw:gas::string as integer), 0) as gas`

3. **Address Format**:
   - Need to confirm if Goldsky provides lowercase addresses or if normalization is needed
   - Ethereum Flipside example shows mixed case, Dune shows uppercase
   - **Assumption**: Likely lowercase already, but Bronze layer should still apply LOWER() for consistency

4. **Topics Array**:
   - Goldsky provides comma-separated string: `"0xabc,0xdef,0x123"`
   - Need to `SPLIT(parquet_raw:topics::string, ',')` to create array
   - Then extract individual topics: `topics[0]`, `topics[1]`, etc.

5. **Null Handling**:
   - Many optional fields (L2-specific, EIP-4844) need `coalesce(try_cast(...), 0)` or `coalesce(..., null)`

6. **Deduplication**:
   - Goldsky macros use `qualify row_number() over (partition by unique_key order by block_timestamp desc) = 1`
   - Suggests parquet may have duplicate records (e.g., from reorgs)

---

## CRITICAL: Layer Responsibilities (MUST FOLLOW)

Before implementing the migration, understand the **STRICT** layer responsibilities. These rules are **NON-NEGOTIABLE** and must be followed exactly:

### RAW Layer: Source Extraction ONLY

**ALLOWED**:
- ✅ Explicit column selection (`parquet_raw:column_name::type`)
- ✅ Type casting for schema enforcement (`::integer`, `::varchar`, `::timestamp_ntz`)
- ✅ `try_cast()` + `coalesce(, 0)` for safe casting
- ✅ Deduplication (`qualify row_number() over (...)`)
- ✅ Date-based incremental filtering (`incremental_processing`, 5-day lookback)
- ✅ Test mode filtering (`test_mode_filter`)

**NOT ALLOWED** (Move to BRONZE):
- ❌ Column renames (`tx_hash` → `transaction_hash`)
- ❌ Address normalization (`LOWER()`)
- ❌ Business logic (timezone conversion, calculations)
- ❌ Row hashing
- ❌ Chain metadata injection
- ❌ ANY transformations beyond type casting

**Rule**: RAW layer is for **unpacking source data only**. Keep source column names AS-IS. Type cast for safety, nothing more.

### BRONZE Layer: Chain-Specific Processing

**This is where ALL chain-specific transformations occur**:

- ✅ **Column renames**: `parquet_raw:transaction_hash` → `transaction_hash`, `log_index` → `event_index`
- ✅ **Address normalization**: `LOWER()` all address columns
- ✅ **Business logic**:
  - Timezone conversion: `CONVERT_TIMEZONE('America/Los_Angeles', 'UTC', ...)`
  - Hex to numeric: `try_to_number('0x' || hex_string, 16)`
  - Transaction type parsing: String → numeric
  - Topics array construction: `SPLIT()` comma-separated string → ARRAY
  - topic_data computation: Concatenate topics[1:3]
- ✅ **Calculations**:
  - `block_date` from `block_timestamp`
  - Transaction fees: `gas_used * effective_gas_price / 1e18`
  - Cumulative gas calculations
- ✅ **Row hashing**: MD5 of mutable columns (`source_row_hash`)
- ✅ **Chain metadata**: Inject `artemis_chain_id`, `vm_type` from `dim_chains`
- ✅ **Metadata columns**: Add `source_system`, `ingested_at`, `updated_at`

**Incremental**: 3-day lookback (`incremental_processing`) + hash filtering (`hash_based_incremental_filter`)

**Rule**: BRONZE is for **normalization and chain-specific logic**. Renames, calculations, business logic all happen here.

### SILVER Layer: Enrichment and Standardization

**Purpose**: VM-agnostic schemas, minimal transformations

- ✅ **Enrichment via joins**: Events → Transactions for `tx_from_address`, `tx_to_address`
- ✅ **UNION operations**: Combine regular + genesis transactions
- ✅ **Schema finalization**: VM-agnostic column names
- ✅ **Hash recomputation** (if enrichment occurs): `md5(concat(bronze_hash, new_field))`
- ✅ **Hash preservation**: Keep `bronze_source_row_hash` for lineage

**NOT ALLOWED**:
- ❌ Heavy transformations (those belong in BRONZE)
- ❌ Business logic (should be in BRONZE or GOLD)

**Incremental**: 3-day lookback + hash filtering

**Rule**: SILVER is for **enrichment and finalization**. Join data together, finalize schemas, minimal transformations.

### GOLD Layer: Production Views

**Purpose**: Production-ready tables with final schema validation

- ✅ **Thin SELECT from Silver**: Simple pass-through or explicit column selection
- ✅ **Business logic flags**: `is_gas_fee`, `is_native_transfer_from_tx` (for downstream filtering)
- ✅ **Test mode filtering**: `test_mode_filter()` for development
- ✅ **Schema validation**: 100% consistency for cross-chain UNION ALL

**Incremental**: 3-day lookback (`incremental_processing`) + test mode

**Rule**: GOLD is a **clean production view**. Minimal transformations, business logic flags only. Ready for UNION ALL.

---

## Migration Plan

### ⚠️ CRITICAL: Schema Files Required

**EVERY layer (RAW, BRONZE, SILVER, GOLD) MUST have a `schema.yml` file**:

**Purpose**:
- **Define data types**: Explicit Snowflake data types for every column (prevents type drift)
- **Document transformations**: Describe what each layer does to the data
- **Enable dbt tests**: Uniqueness, not_null, relationships, accepted_values tests
- **Schema contract**: GOLD schema.yml defines the cross-chain data contract for UNION ALL

**References**:
- RAW: `nextgen_dbt/models/chains/evm/ethereum/flipside/raw/schema.yml`
- BRONZE: `nextgen_dbt/models/chains/evm/ethereum/flipside/bronze/schema.yml`
- SILVER: `nextgen_dbt/models/chains/evm/ethereum/flipside/silver/schema.yml`
- GOLD: `nextgen_dbt/models/chains/evm/ethereum/flipside/gold/schema.yml` ⚠️ **MOST IMPORTANT**

**Time Allocation**: ~6.5 hours total for all schema files (NOT optional)

---

### Phase 0: Prerequisites (REQUIRED BEFORE STARTING)

**⚠️ CRITICAL**: Complete these steps BEFORE implementing any models:

1. **Add Abstract to dim_chains** (30 minutes) ✅ **MANDATORY FIRST STEP**
   - Research correct chain metadata:
     - `chain_id_number`: Abstract's chain ID
     - `coingecko_id`: Abstract's CoinGecko identifier
     - `legacy_chain_agnostic_id`: Format (e.g., `eip155:11124`)
     - `native_token_symbol`: Abstract's native token symbol
   - Add row to `nextgen_dbt/models/dimensions/chains/seeds/chains_seed.csv`
   - Run `dbt seed --select chains_seed`
   - Run `dbt run --select +dim_chains` to build dimension table
   - Verify entry exists: `SELECT * FROM GOLD.CHAINS_METADATA.chains WHERE chain = 'abstract' AND is_current = true`
   - **Why this is critical**: Bronze layer models require `artemis_chain_id` and `vm_type` from `dim_chains` via cross join

2. **Extract Sample Data** (1 hour) ✅ **REQUIRED STEP**
   - Query `raw_abstract_transactions_parquet` (LIMIT 1000)
   - Query `raw_abstract_logs_parquet` (LIMIT 1000)
   - Query `raw_abstract_blocks_parquet` (LIMIT 1000)
   - Save as CSVs in `goldsky/development_assets/sample_data/`:
     - `raw_abstract_blocks_parquet_sample.csv`
     - `raw_abstract_transactions_parquet_sample.csv`
     - `raw_abstract_logs_parquet_sample.csv`
   - **Note**: Traces table does not exist - skip traces implementation

### Phase 1: RAW Layer Implementation

**Goal**: Extract parquet data with explicit column selection and type casting **ONLY** (NO BUSINESS LOGIC)

**Models to Create** (3 models + 1 schema file - NO traces):

1. **`raw_abstract_transactions.sql`**
   - **Source**: `PROD_LANDING.raw_abstract_transactions_parquet`
   - **Reference**: Current `fact_abstract_transactions.sql` (already inline)
   - **Pattern**: Explicit `parquet_raw:column_name::type` extraction
   - **CRITICAL**: Keep source column names AS-IS (NO renames)
     - Example: `parquet_raw:transaction_hash::string as transaction_hash` ✅
     - NOT: `parquet_raw:hash::string as transaction_hash` ❌
   - **Type casting**: Use `try_cast()` + `coalesce(, 0)` for safe numeric casting
     - Example: `coalesce(try_cast(parquet_raw:gas::string as integer), 0) as gas` ✅
   - **NO transformations**: No `LOWER()`, no timezone conversion, no calculations
   - **Incremental**: 5-day lookback (`incremental_processing`)
   - **Test mode**: `test_mode_filter(timestamp_column='block_timestamp', lookback_days=14)`
   - **Deduplication**: `qualify row_number() over (partition by transaction_hash order by block_timestamp desc) = 1`

2. **`raw_abstract_events.sql`**
   - **Source**: `PROD_LANDING.raw_abstract_logs_parquet`
   - **Reference**: `clean_goldsky_events_v2` macro
   - **Pattern**: Extract parquet columns AS-IS
   - **CRITICAL**: Keep `topics` as raw comma-separated string (split in BRONZE, not here)
     - Example: `parquet_raw:topics::string as topics` ✅
     - NOT: `SPLIT(parquet_raw:topics::string, ',') as topics` ❌ (Move to BRONZE)
   - **Handle variance**: Use `coalesce(parquet_raw:contract_address, parquet_raw:address)` for provider variance
   - **NO transformations**: No topic parsing, no array construction
   - **Incremental**: 5-day lookback
   - **Test mode**: `test_mode_filter(timestamp_column='block_timestamp', lookback_days=14)`
   - **Deduplication**: `qualify row_number() over (partition by transaction_hash, log_index order by block_timestamp desc) = 1`

3. **`raw_abstract_blocks.sql`**
   - **Source**: `PROD_LANDING.raw_abstract_blocks_parquet`
   - **Pattern**: Extract parquet columns AS-IS
   - **Reference**: Ethereum `raw_ethereum_blocks.sql` for column structure
   - **NO transformations**: No calculations, no address normalization
   - **Incremental**: 5-day lookback
   - **Test mode**: `test_mode_filter(timestamp_column='block_timestamp', lookback_days=14)`
   - **Deduplication**: `qualify row_number() over (partition by block_number order by block_timestamp desc) = 1`

**Note**: Traces layer is **NOT implemented** - `raw_abstract_traces_parquet` table does not exist in source database.

**RAW Layer Rules (ENFORCE STRICTLY)**:
- ✅ **ONLY type casting**: `::integer`, `::varchar`, `::timestamp_ntz`
- ✅ **ONLY safe casting**: `try_cast()` + `coalesce(, 0)` for nullable numeric fields
- ✅ **Explicit column listing**: All columns explicitly selected (prevents schema drift)
- ✅ **Source column names**: Keep names AS-IS from source (NO renames)
- ✅ **Deduplication**: Handle parquet duplicates via `qualify row_number()`
- ✅ **5-day lookback**: Use `incremental_processing(lookback_days=5)`
- ✅ **Test mode**: Use `test_mode_filter()` for development
- ❌ **NO business logic**: No `LOWER()`, no timezone conversion, no calculations
- ❌ **NO renames**: `tx_hash` stays `tx_hash` (rename in BRONZE)
- ❌ **NO transformations**: Topics stay as string, trace_address stays as string

**Schema Files** (REQUIRED):

4. **`raw/schema.yml`** ✅ **MANDATORY**
   - **Reference**:
     - `nextgen_dbt/models/chains/evm/ethereum/flipside/raw/schema.yml`
     - `nextgen_dbt/models/chains/evm/kaia/dune/raw/schema.yml`
   - **Purpose**: Define data types and tests for RAW layer models
   - **Pattern**: Document each model with:
     - Model name and description
     - Config (materialized, database, schema)
     - All columns with:
       - `name`: Column name
       - `description`: Purpose and format
       - `data_type`: Snowflake data type (e.g., `varchar(16777216)`, `number(38,0)`, `timestamp_ntz(9)`)
   - **Tests**: Define uniqueness and not_null tests for primary keys
   - **Example structure**:
     ```yaml
     version: 2

     models:
       - name: raw_abstract_transactions
         description: "RAW layer for Abstract transactions - parquet extraction ONLY"
         config:
           materialized: incremental
           database: RAW
           schema: ABSTRACT
         columns:
           - name: transaction_hash
             description: "Unique 66-character identifier (0x + 64 hex chars)"
             data_type: varchar(16777216)
           - name: block_number
             description: "Sequential counter of block position"
             data_type: number(38,0)
           # ... (continue for all columns)
     ```

**Sources File**:
- `abstract_sources.yml` already exists in raw directory ✅
- Defines Goldsky parquet sources
- Document column types and parquet access pattern

### Phase 2: BRONZE Layer Implementation

**Goal**: Apply ALL chain-specific transformations (renames, normalization, business logic, calculations)

**THIS IS WHERE MOST WORK HAPPENS** - BRONZE is the transformation powerhouse.

**Models to Create** (3 models + 1 schema file - NO traces):

1. **`bronze_abstract_transactions.sql`**
   - **Reference**: Ethereum `bronze_ethereum_transactions.sql`
   - **Column Renames** (from RAW):
     - NO renames needed (Goldsky uses standard names already)
   - **Address Normalization** (CRITICAL):
     - `lower(from_address) as from_address` ✅
     - `lower(to_address) as to_address` ✅
   - **Calculations**:
     - `block_timestamp::date as block_date` (for clustering)
     - Transaction fee: `receipt_gas_used * receipt_effective_gas_price / 1e18`
   - **Chain Metadata Injection**:
     - Cross join to `dim_chains` where `chain = 'abstract'`
     - Adds: `artemis_chain_id`, `vm_type`
   - **Row Hash Computation**:
     - MD5 of MUTABLE columns ONLY
     - Include: value, gas fields, receipt fields, status, addresses
     - Exclude: block_number, block_timestamp, transaction_hash (immutable)
     - Exclude: ingested_at, updated_at, source_row_hash (metadata)
   - **Metadata Columns**:
     - `source_system = 'goldsky'`
     - `ingested_at = current_timestamp`
     - `updated_at = current_timestamp`
   - **Incremental**: 3-day lookback (`incremental_processing`) + hash filtering (`hash_based_incremental_filter`)
   - **Unique key**: `["transaction_hash"]`

2. **`bronze_abstract_events.sql`**
   - **Reference**: Ethereum `bronze_ethereum_events.sql` + Kaia `bronze_kaia_events.sql`
   - **Column Renames** (from RAW):
     - `log_index` → `event_index` ✅
   - **Address Normalization**:
     - `lower(contract_address) as contract_address` ✅
   - **Business Logic** (Topics Processing):
     - Topics array construction: `SPLIT(topics, ',')` → VARIANT array
     - Extract individual topics: `topics[0] as topic_0`, `topics[1] as topic_1`, etc.
     - Compute topic_data: `concat(substring(topics[1], 3), substring(topics[2], 3), substring(topics[3], 3))`
     - Remove '0x' prefix from topics when concatenating
   - **Calculations**:
     - `block_timestamp::date as block_date`
   - **Chain Metadata Injection**:
     - Cross join to `dim_chains`
   - **Row Hash Computation**:
     - MD5 of (contract_address, topic_0, topic_1, topic_2, topic_3, data)
     - Individual topics (NOT topics array - avoids VARIANT serialization issues)
   - **Metadata Columns**:
     - `source_system = 'goldsky'`
     - `ingested_at = current_timestamp`
     - `updated_at = current_timestamp`
   - **DO NOT** join to transactions here (that's SILVER's job)
   - **Incremental**: 3-day lookback + hash filtering
   - **Unique key**: `["transaction_hash", "event_index"]`

3. **`bronze_abstract_blocks.sql`**
   - **Reference**: Ethereum `bronze_ethereum_blocks.sql`
   - **Address Normalization**:
     - `lower(miner) as miner` ✅
   - **Calculations**:
     - `block_timestamp::date as block_date`
   - **Chain Metadata Injection**:
     - Cross join to `dim_chains`
   - **Row Hash Computation**:
     - MD5 of mutable block fields (exclude immutable: block_number, block_hash, block_timestamp, etc.)
   - **Metadata Columns**:
     - `source_system = 'goldsky'`
     - `ingested_at = current_timestamp`
     - `updated_at = current_timestamp`
   - **Incremental**: 3-day lookback + hash filtering
   - **Unique key**: `["block_number"]`

**Note**: Traces layer is **NOT implemented** - source table does not exist.

**Schema Files** (REQUIRED):

4. **`bronze/schema.yml`** ✅ **MANDATORY**
   - **Reference**:
     - `nextgen_dbt/models/chains/evm/ethereum/flipside/bronze/schema.yml`
     - `nextgen_dbt/models/chains/evm/kaia/dune/bronze/schema.yml`
   - **Purpose**: Define data types and tests for BRONZE layer models
   - **Pattern**: Same as RAW layer schema pattern
   - **Tests**: Define uniqueness, not_null, and relationship tests for primary/foreign keys
   - **Important**: Document all transformations applied in Bronze (address normalization, calculations, etc.)

**BRONZE Layer Rules (ENFORCE STRICTLY)**:
- ✅ **ALL column renames** happen here
- ✅ **ALL address normalization** (LOWER) happens here
- ✅ **ALL business logic** (timezone, hex conversion, type parsing) happens here
- ✅ **ALL calculations** (block_date, fees, topic_data) happen here
- ✅ **Row hashing** computed here (MD5 of mutable columns)
- ✅ **Chain metadata** injected here (artemis_chain_id, vm_type)
- ✅ **3-day lookback**: Use `incremental_processing(lookback_days=3)`
- ✅ **Hash filtering**: Use `hash_based_incremental_filter()`
- ❌ **NO joins to other tables** (except dim_chains - that's metadata, not enrichment)

**Chain Metadata Source**:
- **Critical**: Add Abstract to `dim_chains` seed file first
- Required fields:
  - `chain = 'abstract'`
  - `artemis_chain_id` (EIP-155 format, e.g., `'eip155:2741'` - verify correct chain ID)
  - `vm_type = 'evm'`
  - `coingecko_id` (for native token pricing - likely 'ethereum' for ETH L2)
  - `native_token_symbol = 'ETH'` (verify)
  - `native_token_decimals = 18`

### Phase 3: SILVER Layer Implementation

**Goal**: Enrichment via joins, VM-agnostic schemas, UNION bronze sources (MINIMAL transformations)

**SILVER is for JOINING data together and FINALIZING schemas**

**Models to Create** (3 models + 1 schema file - NO traces):

1. **`silver_abstract_transactions.sql`**
   - **Reference**: Ethereum `silver_ethereum_transactions.sql`
   - **Transformations** (MINIMAL):
     - `tx_succeeded`: `case when receipt_status = '1' then true else false end` (boolean conversion)
     - Schema alignment with Ethereum (ensure identical column order)
     - Preserve Bronze `source_row_hash` (simple pass-through, no enrichment)
   - **UNION operations**: If genesis transactions exist, UNION with bronze_abstract_genesis_transactions
   - **NO heavy transformations** (those belong in BRONZE)
   - **Incremental**: 3-day lookback + hash filtering
   - **Unique key**: `["transaction_hash"]`

2. **`silver_abstract_events.sql`**
   - **Reference**: Ethereum `silver_ethereum_events.sql` + Kaia `silver_kaia_events.sql`
   - **Enrichment via JOIN**:
     - Goldsky does NOT provide tx_from_address/tx_to_address in logs (unlike Dune)
     - Join to `silver_abstract_transactions` to enrich with:
       - `origin_from_address` (transaction from_address)
       - `origin_to_address` (transaction to_address)
       - `origin_function_signature` (transaction input signature)
       - `tx_succeeded` (transaction success status)
   - **Hash Recomputation** (because we're enriching):
     - Preserve Bronze hash: `source_row_hash as bronze_source_row_hash`
     - Compute NEW Silver hash: `md5(concat_ws('|', bronze_source_row_hash, lower(origin_from_address)))`
     - Hash of hash + new enrichment fields
   - **NO heavy transformations** (topics already parsed in BRONZE)
   - **Incremental**: 3-day lookback + hash filtering (use bronze_source_row_hash for filter)
   - **Unique key**: `["transaction_hash", "event_index"]`

3. **`silver_abstract_blocks.sql`**
   - **Reference**: Ethereum `silver_ethereum_blocks.sql`
   - **Transformations** (MINIMAL):
     - Simple SELECT from Bronze
     - Ensure schema alignment with Ethereum (column order)
     - Preserve Bronze `source_row_hash`
   - **NO enrichment needed** (blocks are self-contained)
   - **Incremental**: 3-day lookback + hash filtering
   - **Unique key**: `["block_number"]`

**Note**: Traces layer is **NOT implemented** - source table does not exist.

**Schema Files** (REQUIRED):

4. **`silver/schema.yml`** ✅ **MANDATORY**
   - **Reference**:
     - `nextgen_dbt/models/chains/evm/ethereum/flipside/silver/schema.yml`
     - `nextgen_dbt/models/chains/evm/kaia/dune/silver/schema.yml`
   - **Purpose**: Define data types and comprehensive tests for SILVER layer models
   - **Pattern**: Same as RAW/BRONZE layer schema pattern
   - **Tests**: SILVER is where MOST tests are defined (uniqueness, not_null, relationships, accepted_values)
   - **Important**: Silver is the materialized incremental table, so this is where performance-critical tests run

**SILVER Layer Rules (ENFORCE STRICTLY)**:
- ✅ **Enrichment via joins**: Events → Transactions (add origin addresses)
- ✅ **UNION operations**: Combine regular + genesis (if applicable)
- ✅ **Schema finalization**: VM-agnostic column names, identical column order
- ✅ **Hash recomputation** (if enrichment): `md5(concat(bronze_hash, new_field))`
- ✅ **Hash preservation**: Keep `bronze_source_row_hash` for lineage
- ✅ **3-day lookback**: Use `incremental_processing(lookback_days=3)`
- ✅ **Hash filtering**: Use `hash_based_incremental_filter()`
- ❌ **NO heavy transformations** (those belong in BRONZE)
- ❌ **NO business logic** (address normalization already done in BRONZE)
- ❌ **NO calculations** (block_date already computed in BRONZE)

### Phase 4: GOLD Layer Implementation

**Goal**: Production-ready tables with business logic flags (THIN LAYER, mostly SELECT)

**GOLD is a CLEAN VIEW of Silver with minimal additions**

**Models to Create** (3 models + 1 schema file - NO traces):

1. **`gold_abstract_transactions.sql`**
   - **Reference**: Ethereum `gold_ethereum_transactions.sql`
   - **Transformations** (MINIMAL):
     - Explicit column selection from Silver (or SELECT * if schemas match exactly)
     - **Business logic flags** (for downstream filtering):
       - `is_gas_fee`: `case when receipt_gas_used > 0 and gas_price is not null then true else false end`
       - `is_native_transfer_from_tx`: `case when value > 0 and to_address is not null and to_address != '0x0000000000000000000000000000000000000000' then true else false end`
     - Test mode filtering: `test_mode_filter(timestamp_column='block_date', lookback_days=30)`
   - **Incremental**: 3-day lookback (`incremental_processing`) + test mode
   - **Unique key**: `["transaction_hash"]`
   - **NO hash filtering** (thin pass-through, timestamp-based is sufficient)

2. **`gold_abstract_events.sql`**
   - **Reference**: Ethereum `gold_ethereum_events.sql`
   - **Transformations** (MINIMAL):
     - Simple SELECT * from Silver (pass-through)
     - Test mode filtering: `test_mode_filter(timestamp_column='block_date', lookback_days=30)`
   - **Incremental**: 3-day lookback + test mode
   - **Unique key**: `["transaction_hash", "event_index"]`
   - **NO business logic** (events don't need flags)

3. **`gold_abstract_blocks.sql`**
   - **Reference**: Ethereum `gold_ethereum_blocks.sql`
   - **Transformations** (MINIMAL):
     - Simple SELECT * from Silver (pass-through)
     - Test mode filtering: `test_mode_filter(timestamp_column='block_date', lookback_days=30)`
   - **Incremental**: 3-day lookback + test mode
   - **Unique key**: `["block_number"]`
   - **NO business logic** (blocks don't need flags)

**Note**: Traces layer is **NOT implemented** - source table does not exist.

**Schema Files** (REQUIRED):

4. **`gold/schema.yml`** ✅ **MANDATORY**
   - **Reference**:
     - `nextgen_dbt/models/chains/evm/ethereum/flipside/gold/schema.yml` (most comprehensive)
     - `nextgen_dbt/models/chains/evm/kaia/dune/gold/schema.yml`
   - **Purpose**: Define data types for GOLD layer models (PRODUCTION SCHEMA)
   - **Pattern**: Same as other layers, but with note that tests are defined on Silver layer
   - **Tests**: Gold is typically a VIEW, so tests reference Silver layer (avoids full table scans)
   - **Important**: MUST match Ethereum/Kaia schemas EXACTLY for UNION ALL to work
   - **Critical**: This schema defines the contract for cross-chain data integration
   - **Example note pattern**:
     ```yaml
     models:
       - name: gold_abstract_transactions
         description: "Gold layer for Abstract transactions - production-grade (view over Silver)"
         config:
           materialized: view
           database: GOLD
           schema: ABSTRACT
         # NOTE: Tests are defined on Silver layer (the underlying materialized table)
         # Gold is a view, so tests here would cause full table scans of Silver
         columns:
           - name: transaction_hash
             description: "Unique 66-character identifier (0x + 64 hex chars)"
             data_type: varchar(16777216)
             # NOTE: Tests are defined on Silver layer
     ```

**GOLD Layer Rules (ENFORCE STRICTLY)**:
- ✅ **Thin SELECT from Silver**: Minimal transformations, mostly pass-through
- ✅ **Business logic flags**: Simple boolean flags for downstream filtering (is_gas_fee, is_native_transfer)
- ✅ **Test mode filtering**: Use `test_mode_filter()` for development
- ✅ **100% schema consistency**: Must match other EVM chains exactly (enables UNION ALL)
- ✅ **3-day lookback**: Use `incremental_processing(lookback_days=3)`
- ✅ **Test mode**: Use `test_mode_filter(timestamp_column='block_date', lookback_days=30)`
- ❌ **NO heavy transformations** (those belong in BRONZE or SILVER)
- ❌ **NO address normalization** (already done in BRONZE)
- ❌ **NO complex calculations** (already done in BRONZE)
- ❌ **NO joins** (already done in SILVER)

**Note**: GOLD can be materialized as views or incremental tables depending on performance needs. For Abstract, incremental tables recommended for consistency with other chains.

### Phase 5: Unified Layer Integration

**Goal**: Add Abstract to cross-chain UNION ALL tables

**Models to Update**:

1. **`fact_evm_transactions.sql`** (in `nextgen_dbt/models/chains/evm/all/`)
   - Add UNION ALL:
   ```sql
   union all
   select * from {{ ref("gold_abstract_transactions") }} ga
   where {{ chain_aware_incremental_filter(
       table_alias='ga',
       unique_key_columns='transaction_hash',
       date_column='block_date',
       hash_column='source_row_hash',
       lookback_days=3
   ) }}
   ```

2. **`fact_evm_events.sql`**
   - Add UNION ALL for Abstract events

3. **`fact_evm_blocks.sql`**
   - Add UNION ALL for Abstract blocks

**Note**: Traces are **NOT added** to unified layer - source table does not exist for Abstract.

**Key Considerations**:
- ✅ **Chain-aware incremental** (new chain gets full historical load)
- ✅ **Hash-based filtering** (existing chains get 3-day + hash filtering)
- ✅ **No downstream changes needed** (CORE layer automatically includes Abstract)

### Phase 6: CORE Layer (No Changes Needed)

**Goal**: Verify CORE layer automatically processes Abstract data

**Models to Verify**:

1. **`fact_evm_native_transfers.sql`**
   - Should automatically process Abstract transactions (native transfers from tx.value only)
   - **Note**: Abstract does NOT have traces, so native transfers will only come from transaction values
   - Chain-aware incremental handles new chain (full historical load on first run)

2. **`fact_evm_decoded_events.sql`**
   - Should automatically decode Abstract events via UDF
   - Depends on `dim_events_silver` (external dependency)

3. **`fact_evm_token_transfers.sql`**
   - Should automatically extract Transfer events from Abstract decoded events

4. **`fact_evm_transfers.sql`**
   - Should automatically UNION Abstract native + token transfers

5. **`fact_evm_address_credits.sql`, `fact_evm_address_debits.sql`, `agg_evm_address_balances.sql`**
   - Should automatically compute balances for Abstract addresses

**Key Considerations**:
- ✅ **Zero code changes** needed in CORE layer
- ✅ **Chain-aware incremental** automatically handles new chain
- ✅ **Verify pricing** joins work (Abstract needs coingecko_id in dim_chains)

---

## Migration Effort Estimate

### Time Estimates (per model type)

| Layer | Model | Complexity | Estimated Time |
|-------|-------|------------|----------------|
| **RAW** | raw_abstract_transactions | Low (reference exists) | 1 hour |
| | raw_abstract_events | Low | 1 hour |
| | raw_abstract_blocks | Low | 1 hour |
| | raw/schema.yml | Low | 1 hour |
| | abstract_sources.yml (exists) | - | - |
| **BRONZE** | bronze_abstract_transactions | Medium | 2 hours |
| | bronze_abstract_events | Medium | 2 hours |
| | bronze_abstract_blocks | Low | 1 hour |
| | bronze/schema.yml | Medium | 1.5 hours |
| **SILVER** | silver_abstract_transactions | Medium | 1.5 hours |
| | silver_abstract_events | Medium (may need join) | 2 hours |
| | silver_abstract_blocks | Low | 1 hour |
| | silver/schema.yml (with tests) | Medium | 2 hours |
| **GOLD** | gold_abstract_transactions | Low | 1 hour |
| | gold_abstract_events | Low | 30 min |
| | gold_abstract_blocks | Low | 30 min |
| | gold/schema.yml (CRITICAL) | Medium | 2 hours |
| **UNIFIED** | Update 3 unified models (transactions, events, blocks) | Low | 1 hour |
| **Note** | Traces layer skipped (source table does not exist) | - | - |
| **SCHEMA VALIDATION** | Verify schema alignment with Ethereum/Kaia | - | 1 hour |
| **TESTING** | Build + validate all layers | - | 2-4 hours |
| **DOCUMENTATION** | Create ABSTRACT_GOLDSKY_MIGRATION_GUIDE.md | - | 2 hours |

**Total Estimated Time**: 26-30 hours (3.25-3.75 days of focused work)

**Note**: Schema file creation adds ~6.5 hours to original estimate, but is MANDATORY for production readiness

**Note**: Reduced from original estimate due to no traces layer. Implementation includes:
- ✅ **3 models per layer**: transactions, events, blocks
- ❌ **Traces skipped**: Source table does not exist

### Complexity Factors

**Low Complexity**:
- Abstract has NO chain-specific conditionals in legacy macros
- Goldsky format is consistent (similar to current transactions implementation)
- Reference implementations exist (Ethereum, Kaia)
- Clear layered architecture patterns established

**Medium Complexity**:
- Parquet column extraction requires careful type casting
- Bronze layer requires understanding hash computation patterns
- Silver layer may need transaction join for event enrichment
- Schema alignment must be exact for UNION ALL

**High Complexity**:
- None identified (Abstract is a standard EVM chain)

---

## Risks and Mitigations

### Risk 1: Goldsky Data Format Assumptions

**Risk**: Assumptions about parquet structure may be incorrect

**Mitigation**:
- Extract sample data from `raw_abstract_*_parquet` tables first
- Validate column names and types before implementing RAW layer
- Reference existing `fact_abstract_transactions.sql` (already parses parquet)

### Risk 2: Missing Transaction Addresses in Events

**Risk**: Goldsky may not provide tx_from/tx_to in logs (unlike Dune)

**Impact**: Silver events model needs join to transactions

**Mitigation**:
- Check Goldsky logs table for TX_FROM_HEX/TX_TO_HEX columns
- If missing, implement join pattern in Silver (like Ethereum Flipside)
- Add comment documenting Goldsky limitation

### Risk 3: Schema Alignment Issues

**Risk**: Abstract Gold schema doesn't match Ethereum exactly

**Impact**: UNION ALL fails with type mismatch errors

**Mitigation**:
- Use schema alignment checklist from Dune migration guide
- Run `DESCRIBE TABLE` on Ethereum Gold vs Abstract Gold
- Test UNION ALL with small dataset before full build

### Risk 4: Pricing Data Availability

**Risk**: Abstract native token coingecko_id not yet in dim_chains

**Impact**: Native transfers won't have USD pricing

**Mitigation**:
- Add Abstract to dim_chains seed BEFORE starting migration
- Verify coingecko_id exists and pricing data is available
- Add fallback pricing logic if needed (like genesis transactions)

### Risk 5: External Dependency (dim_events_silver)

**Risk**: decoded_events depends on external table not in dbt lineage

**Impact**: Event decoding may fail if dim_events_silver doesn't have Abstract event signatures

**Mitigation**:
- Verify dim_events_silver contains common EVM event signatures
- Add Abstract-specific event signatures if needed
- Document external dependency in migration notes

---

## Prerequisites

Before starting migration:

1. **Add Abstract to dim_chains**:
   ```csv
   chain,artemis_chain_id,vm_type,chain_id_number,coingecko_id,native_token_symbol,native_token_decimals
   abstract,eip155:XXXXX,evm,XXXXX,ethereum,ETH,18
   ```
   - Find correct chain_id_number (EIP-155 ID)
   - Confirm coingecko_id (likely 'ethereum' for L2 using ETH)

2. **Sample Data Extraction**:
   - Extract 1000 rows from each parquet table
   - Document column names, types, and sample values
   - Save as CSV in `development_assets/sample_data/`

3. **Review Current Abstract Usage**:
   - Identify downstream models depending on `fact_abstract_*`
   - Document breaking changes (if any)
   - Plan migration strategy for downstream dependencies

4. **Environment Setup**:
   - Ensure Snowflake permissions for BRONZE, SILVER, GOLD databases
   - Verify access to PROD_LANDING.raw_abstract_*_parquet tables
   - Create Abstract warehouse (if not exists)

---

## Post-Migration Validation

### Data Quality Checks

1. **Row Count Validation**:
   ```sql
   -- RAW vs BRONZE vs SILVER vs GOLD should have same counts
   select 'raw' as layer, count(*) from raw_abstract_transactions
   union all
   select 'bronze', count(*) from bronze_abstract_transactions
   union all
   select 'silver', count(*) from silver_abstract_transactions
   union all
   select 'gold', count(*) from gold_abstract_transactions
   ```

2. **Legacy vs NextGen Comparison**:
   ```sql
   -- Compare legacy fact_abstract_events with gold_abstract_events
   select
       'legacy' as source,
       count(*) as row_count,
       count(distinct transaction_hash) as unique_txs,
       min(block_timestamp) as earliest_block,
       max(block_timestamp) as latest_block
   from fact_abstract_events
   union all
   select
       'nextgen',
       count(*),
       count(distinct transaction_hash),
       min(block_timestamp),
       max(block_timestamp)
   from gold_abstract_events
   ```

3. **Schema Alignment Test**:
   ```sql
   -- Test UNION ALL with Ethereum (should not error)
   select * from gold_ethereum_transactions where 1=0
   union all
   select * from gold_abstract_transactions where 1=0
   ```

4. **Native Transfers Validation**:
   ```sql
   -- Verify native transfers are computed correctly
   select
       count(*) as transfer_count,
       sum(amount_raw) as total_amount_raw,
       sum(amount_usd) as total_amount_usd
   from fact_evm_native_transfers
   where artemis_chain_id = 'eip155:XXXXX'  -- Abstract chain ID
   ```

### Performance Benchmarks

1. **Build Times**:
   - RAW layer: Expected < 5 minutes (test mode)
   - BRONZE layer: Expected < 10 minutes (test mode)
   - SILVER layer: Expected < 10 minutes (test mode)
   - GOLD layer: Expected < 5 minutes (test mode)

2. **Incremental Efficiency**:
   - Hash filtering should skip 60-70% of unchanged records
   - Monitor merge operation row counts

3. **Partition Pruning**:
   - Verify clustering on [artemis_chain_id, block_date]
   - Query should prune 90%+ partitions with chain + date filter

---

## Success Criteria

Migration is complete when:

1. ✅ All RAW, BRONZE, SILVER, GOLD models build successfully
2. ✅ **All schema.yml files created** (RAW, BRONZE, SILVER, GOLD) with data types and tests defined
3. ✅ Abstract added to unified EVM tables (transactions, events, blocks)
4. ✅ Row counts match between legacy and NextGen (within 1% tolerance)
5. ✅ **Schema alignment validated** (UNION ALL succeeds, data types match exactly)
6. ✅ **dbt test passes** all tests defined in schema.yml files (uniqueness, not_null, relationships)
7. ✅ CORE layer automatically processes Abstract (native transfers, decoded events, balances)
8. ✅ Test mode builds complete in < 30 minutes
9. ✅ Full refresh builds complete in < 4 hours
10. ✅ Incremental builds complete in < 15 minutes (3-day lookback)
11. ✅ Pricing data joins successfully (USD amounts populated)
12. ✅ Documentation complete (ABSTRACT_GOLDSKY_MIGRATION_GUIDE.md)

---

## Next Steps

### Immediate Actions

1. **Add Abstract to dim_chains** (30 minutes)
   - Research correct chain_id_number and coingecko_id
   - Add row to chains seed file
   - Run `dbt seed --select chains_seed`

2. **Extract Sample Data** (1 hour) ✅ **REQUIRED STEP**
   - Query `raw_abstract_transactions_parquet` (LIMIT 1000)
   - Query `raw_abstract_logs_parquet` (LIMIT 1000)
   - Query `raw_abstract_blocks_parquet` (LIMIT 1000)
   - Save as CSVs in `goldsky/development_assets/sample_data/`:
     - `raw_abstract_blocks_parquet_sample.csv`
     - `raw_abstract_transactions_parquet_sample.csv`
     - `raw_abstract_logs_parquet_sample.csv`
   - **Note**: Traces table does not exist - skip traces implementation

3. **Create Directory Structure** (15 minutes)
   ```
   nextgen_dbt/models/chains/evm/abstract/
   ├── goldsky/
   │   ├── raw/
   │   ├── bronze/
   │   ├── silver/
   │   ├── gold/
   │   └── development_assets/
   │       ├── sample_data/
   │       └── ABSTRACT_GOLDSKY_MIGRATION_GUIDE.md
   ```

4. **Start with RAW Layer** (3 hours)
   - Implement `raw_abstract_transactions.sql` (reference existing fact_abstract_transactions)
   - Implement `raw_abstract_events.sql`
   - Implement `raw_abstract_blocks.sql`
   - Create `abstract_sources.yml`
   - Test with `--vars '{"test_mode": true}'`
   - **Note**: Skip traces - source table does not exist

### Future Phases

- **Week 1**: RAW + BRONZE layers
- **Week 2**: SILVER + GOLD layers
- **Week 3**: Unified layer integration + CORE validation
- **Week 4**: Full testing, documentation, legacy deprecation

---

## Appendix: Key File References

### Legacy Files (to be deprecated)
- `/Users/chris/Projects/dbt/models/staging/abstract/fact_abstract_events.sql`
- `/Users/chris/Projects/dbt/models/staging/abstract/fact_abstract_token_transfers.sql`
- `/Users/chris/Projects/dbt/models/staging/abstract/fact_abstract_transactions.sql`
- `/Users/chris/Projects/dbt/models/staging/abstract/fact_abstract_decoded_events.sql`

### Legacy Macros (to be inlined/replaced)
- `/Users/chris/Projects/dbt/macros/goldsky/clean_goldsky_events_v2.sql`
- `/Users/chris/Projects/dbt/macros/goldsky/clean_goldsky_transactions.sql`
- `/Users/chris/Projects/dbt/macros/goldsky/clean_goldsky_traces.sql`
- `/Users/chris/Projects/dbt/macros/goldsky/clean_goldsky_evm_native_token_transfers.sql`
- `/Users/chris/Projects/dbt/macros/standardization/decode_artemis_events.sql`

### Reference Implementations
- `/Users/chris/Projects/dbt/nextgen_dbt/models/chains/evm/ethereum/flipside/` (Flipside provider)
- `/Users/chris/Projects/dbt/nextgen_dbt/models/chains/evm/kaia/dune/` (Dune provider)

### Migration Guides
- `/Users/chris/Projects/dbt/nextgen_dbt/documentation/agents/DUNE_CHAIN_MIGRATION_GUIDE.md`
- (To be created: GOLDSKY_CHAIN_MIGRATION_GUIDE.md)

### System Documentation
- `/Users/chris/Projects/dbt/nextgen_dbt/documentation/overview/OVERVIEW.md`
- `/Users/chris/Projects/dbt/nextgen_dbt/documentation/overview/PROCESS_FLOW.md`
- `/Users/chris/Projects/dbt/nextgen_dbt/documentation/overview/ARCHITECTURE.md`

---

## Conclusion

Abstract migration from legacy Goldsky macros to NextGen layered architecture is **LOW-TO-MEDIUM COMPLEXITY** with an estimated effort of **26-30 hours**. The chain has no special business logic requirements, and clear reference implementations exist for both Flipside and Dune providers. The main work involves:

1. **Prerequisites**: Add to dim_chains + extract sample data (1.5 hours)
2. **RAW layer** (4 hours): 3 models + schema.yml with data types
3. **BRONZE layer** (6.5 hours): 3 models + schema.yml with transformations documented
4. **SILVER layer** (6.5 hours): 3 models + schema.yml with comprehensive tests
5. **GOLD layer** (4 hours): 3 models + schema.yml (CRITICAL - defines cross-chain schema contract)
6. **Unified layer integration** (1 hour): Add to fact_evm_transactions, fact_evm_events, fact_evm_blocks
7. **Schema validation** (1 hour): Verify UNION ALL compatibility with Ethereum/Kaia
8. **Testing and validation** (3 hours): dbt test + data quality checks
9. **Documentation** (2 hours): ABSTRACT_GOLDSKY_MIGRATION_GUIDE.md

**Total Estimated Time**: 26-30 hours (3.25-3.75 days of focused work)

**Note**: Schema files add ~6.5 hours but are MANDATORY - they define data types, document transformations, and enable dbt testing framework

The migration follows established patterns from Ethereum (Flipside) and Kaia (Dune), making it a **straightforward replication** of proven architecture. Once complete, Abstract will automatically flow through the CORE layer for native transfers, token transfers, decoded events, and address balances with **zero additional code changes**.

This migration will serve as the **third reference implementation** (after Ethereum/Flipside and Kaia/Dune) and will establish the **Goldsky migration pattern** for future chains using the same data provider.
