# Goldsky Chain Migration Guide

## Overview

This guide provides a comprehensive overview of migrating a blockchain from Goldsky into the nextgen_dbt multi-chain data pipeline. The migration process transforms raw Goldsky parquet data through a layered architecture (RAW → BRONZE → SILVER → GOLD) to produce standardized, chain-agnostic analytics tables.

**Data Provider**: Goldsky (parquet files in Snowflake)

**Example Implementation**: Abstract (`nextgen_dbt/models/chains/evm/abstract/goldsky/`)

---

## Migration Architecture

### Layer Responsibilities

The migration follows a strict layered architecture with clear responsibilities:

#### **RAW Layer**
- **Purpose**: Extract all columns AS-IS from Goldsky parquet source
- **Responsibilities**:
  - Explicit column listing with parquet extraction (`parquet_raw:column_name::type`)
  - Type casting for schema enforcement (NOT data transformation)
  - Incremental loading with date-based filtering (5-day lookback)
  - Test mode filtering (14-day default)
  - **NO data transformations** (no LOWER(), no value conversions, no renames)
- **Output**: Raw Goldsky parquet data with enforced schema contract

#### **BRONZE Layer**
- **Purpose**: Schema alignment, transformations, and enrichment
- **Responsibilities**:
  - Map Goldsky columns to standardized schema
  - Address normalization (LOWER() all address columns)
  - Hex string to numeric conversions (robust handling with 0x prefix detection)
  - **Nonce conversion (blocks)**: **CRITICAL - Goldsky provides NONCE as hex string WITH 0x prefix**
    - Use: `case when nonce like '0x%' then try_to_number(nonce, 16) else try_cast(nonce as number) end`
    - **Must convert to `number(38,0)`** to match unified schema
    - **Reference**: See `bronze_abstract_blocks.sql` for implementation
  - Topics array construction: Split comma-separated string → VARIANT array
  - Transaction fee computation
  - **L1/L2 fields**: Extract `l1_fee` and `l1_transaction_metadata` for L2 chains
  - Chain metadata enrichment (artemis_chain_id, vm_type from gold_chains_metadata)
  - Row hash computation for incremental efficiency
- **Output**: Standardized schema aligned with reference chain (e.g., Ethereum)

#### **SILVER Layer**
- **Purpose**: Final schema standardization and enrichment
- **Responsibilities**:
  - Select from Bronze (minimal transformations)
  - Preserve Bronze hash for lineage tracking
  - Recompute Silver hash if enrichment occurs
  - Enrich events with transaction data (if tx addresses not in logs)
  - Builder enrichment (if applicable, usually NULL for L2s)
  - Computed metrics (e.g., block_burn)
- **Output**: Production-ready standardized data

#### **GOLD Layer**
- **Purpose**: Clean incremental tables (merge strategy) over Silver for consumption
- **Responsibilities**:
  - Simple SELECT * from Silver (or explicit column selection)
  - No transformations
  - Clean abstraction for unified/OUTPUTS layers
- **Output**: Incremental tables ready for UNION ALL in unified EVM layer

---

## Goldsky Schema Reference

**Purpose:** Complete reference for Goldsky parquet table schemas used in EVM chain migrations. This section summarizes the column structures from parquet files to help analysts understand Goldsky's data format.

**Source:** Parquet files in `LANDING_DATABASE.PROD_LANDING` schema

**Note:** Goldsky stores data in parquet format with a JSON-like column (`parquet_raw`) that contains all fields. Access pattern: `parquet_raw:column_name::type`

### Overview

Goldsky provides blockchain data in parquet format with consistent schemas across EVM chains. This section describes the standard column structures for:
- **Blocks** (`raw_{chain}_blocks_parquet` table)
- **Transactions** (`raw_{chain}_transactions_parquet` table)
- **Logs/Events** (`raw_{chain}_logs_parquet` table)
- **Traces** (`raw_{chain}_traces_parquet` table) - **May not be available for all chains**

**Critical Access Pattern:** All columns are accessed via `parquet_raw:column_name::type` syntax in Snowflake.

### Blocks Table Schema

**Source Table:** `LANDING_DATABASE.PROD_LANDING.raw_{chain}_blocks_parquet`

#### Columns

| Column Name | Data Type | Description | Notes |
|------------|-----------|-------------|-------|
| `number` | `number(38,0)` | Block number | Primary key |
| `hash` | `varchar` | Block hash | |
| `block_timestamp` | `timestamp_ntz` | Block timestamp (UTC) | ✅ Already in UTC |
| `transaction_count` | `number(38,0)` | Number of transactions in block | |
| `size` | `varchar` | Block size in bytes (string) | **CRITICAL**: May be hex string (0x prefix) or decimal |
| `miner` | `varchar` | Miner address (string) | Lowercase in Bronze |
| `extra_data` | `varchar` | Extra data | |
| `parent_hash` | `varchar` | Parent block hash | |
| `gas_used` | `varchar` | Total gas consumed (string) | **CRITICAL**: May be hex string (0x prefix) or decimal |
| `gas_limit` | `varchar` | Maximum gas allowed (string) | **CRITICAL**: May be hex string (0x prefix) or decimal |
| `base_fee_per_gas` | `varchar` | Base fee per gas in Wei (string) | **CRITICAL**: May be hex string (0x prefix) or decimal |
| `difficulty` | `varchar` | Mining difficulty (string) | **CRITICAL**: May be hex string (0x prefix) or decimal |
| `sha3_uncles` | `varchar` | SHA3 uncles hash | |
| `nonce` | `varchar` | Block nonce (hex string WITH 0x prefix, e.g., `0x0000000000000000`) | **CRITICAL**: Convert to `number(38,0)` in Bronze |
| `state_root` | `varchar` | State root hash | |
| `logs_bloom` | `varchar` | Logs bloom filter | |

#### Key Observations

- **String Numeric Fields**: Many numeric fields (size, gas_used, gas_limit, base_fee_per_gas, difficulty, nonce) are provided as VARCHAR strings
- **Hex String Handling**: Numeric fields may be hex strings with `0x` prefix OR decimal strings
  - **Pattern**: Use `case when field like '0x%' then try_to_number(field, 16) else try_cast(field as number) end`
  - **Reference**: See `bronze_abstract_blocks.sql` for robust hex/decimal handling
- **NONCE**: **CRITICAL** - Provided as hex string WITH 0x prefix (e.g., `0x0000000000000000`)
  - **Must convert to `number(38,0)`** in Bronze using hex-aware conversion
  - **Pattern differs from Dune** (which has NO 0x prefix) and Flipside (which is already numeric)
- **Timestamps**: Already in UTC (no timezone conversion needed)
- **Missing Fields**: Some fields may not be available (e.g., `receipts_root`, `transactions_root`, `withdrawals`, `blob_gas_used`, `excess_blob_gas`) - NULL pad in Bronze

### Transactions Table Schema

**Source Table:** `LANDING_DATABASE.PROD_LANDING.raw_{chain}_transactions_parquet`

#### Columns

| Column Name | Data Type | Description | Notes |
|------------|-----------|-------------|-------|
| `transaction_hash` | `varchar` | Transaction hash | Lowercase in Bronze |
| `block_hash` | `varchar` | Block hash containing transaction | |
| `block_number` | `number(38,0)` | Block number | |
| `transaction_index` | `number(38,0)` | Transaction index in block | |
| `block_timestamp` | `timestamp_ntz` | Block timestamp (UTC) | ✅ Already in UTC |
| `from_address` | `varchar` | Sender address | Lowercase in Bronze |
| `to_address` | `varchar` | Recipient address | Lowercase in Bronze |
| `value` | `varchar` | Transaction value (string, hex or decimal) | **CRITICAL**: May be hex (0x prefix) OR decimal string |
| `gas` | `varchar` | Gas limit (string) | Convert to number in Bronze |
| `gas_price` | `varchar` | Gas price in Wei (string) | ✅ Already in Wei (no Gwei conversion needed) |
| `input` | `varchar` | Transaction input data (hex) | |
| `max_fee_per_gas` | `varchar` | Max fee per gas EIP-1559 (string) | May be empty string |
| `max_priority_fee_per_gas` | `varchar` | Max priority fee EIP-1559 (string) | May be empty string |
| `transaction_type` | `varchar` | Transaction type (string numeric) | Convert to number in Bronze |
| `nonce` | `varchar` | Transaction nonce (string numeric) | Convert to number in Bronze |
| `receipt_cumulative_gas_used` | `varchar` | Cumulative gas used (string) | Convert to number in Bronze |
| `receipt_gas_used` | `varchar` | Gas used (string) | Convert to number in Bronze |
| `receipt_contract_address` | `varchar` | Contract creation address | |
| `receipt_status` | `varchar` | Transaction status ('0' or '1') | Convert to boolean in Bronze |
| `receipt_effective_gas_price` | `varchar` | Effective gas price in Wei (string) | ✅ Already in Wei |
| `receipt_root_hash` | `varchar` | Receipt root hash | |
| `receipt_l1_fee` | `varchar` | L1 fee (L2 only, string) | **L2 ONLY**: Populate for L2 chains, NULL for L1 |
| `receipt_l1_gas_used` | `varchar` | L1 gas used (L2 only, string) | **L2 ONLY**: Populate for L2 chains, NULL for L1 |
| `receipt_l1_gas_price` | `varchar` | L1 gas price (L2 only, string) | **L2 ONLY**: Populate for L2 chains, NULL for L1 |
| `receipt_l1_fee_scalar` | `varchar` | L1 fee scalar (L2 only, string) | **L2 ONLY**: Populate for L2 chains, NULL for L1 |
| `receipt_l1_blob_base_fee` | `varchar` | L1 blob base fee (L2 only, string) | **L2 ONLY**: Populate for L2 chains, NULL for L1 |
| `receipt_l1_blob_base_fee_scalar` | `number(38,0)` | L1 blob base fee scalar (L2 only) | **L2 ONLY**: Populate for L2 chains, NULL for L1 |
| `receipt_l1_block_number` | `number(38,0)` | L1 block number (L2 only) | **L2 ONLY**: Populate for L2 chains, NULL for L1 |
| `receipt_l1_base_fee_scalar` | `number(38,0)` | L1 base fee scalar (L2 only) | **L2 ONLY**: Populate for L2 chains, NULL for L1 |
| `blob_versioned_hashes` | `varchar` | Blob versioned hashes (EIP-4844) | May be NULL |
| `max_fee_per_blob_gas` | `varchar` | Max fee per blob gas (string) | May be empty string |
| `gateway_fee` | `number(38,0)` | Gateway fee (L2 only) | **L2 ONLY**: May be NULL |
| `fee_currency` | `varchar` | Fee currency (L2 only) | **L2 ONLY**: May be NULL |
| `gateway_fee_recipient` | `varchar` | Gateway fee recipient (L2 only) | **L2 ONLY**: May be NULL |
| `id` | `varchar` | Goldsky internal ID | Not used in Bronze+ |

#### Key Observations

- **String Numeric Fields**: Most numeric fields are VARCHAR strings requiring conversion
- **Gas Prices**: ✅ Already in Wei (no Gwei conversion needed, unlike Flipside)
- **Value Format**: May be hex string with 0x prefix OR decimal string
  - **Pattern**: `coalesce(try_to_number(nullif(trim(value), ''), 16), try_to_number(nullif(trim(value), '')))`
- **L2 Fields**: `receipt_l1_*` fields are populated for L2 chains, must be NULL for L1 chains
- **Transaction Status**: String '0' or '1' → convert to boolean in Bronze
- **Missing Signature Fields**: Goldsky does NOT provide r, s, v, y_parity fields - NULL pad in Bronze
- **Missing Access List**: Goldsky does NOT provide `access_list` or `authorization_list` - NULL pad in Bronze

### Logs/Events Table Schema

**Source Table:** `LANDING_DATABASE.PROD_LANDING.raw_{chain}_logs_parquet`

**Note:** Goldsky calls this `logs`, but it's equivalent to `events` in other providers.

#### Columns

| Column Name | Data Type | Description | Notes |
|------------|-----------|-------------|-------|
| `transaction_hash` | `varchar` | Transaction hash | Lowercase in Bronze |
| `block_hash` | `varchar` | Block hash | |
| `block_number` | `number(38,0)` | Block number | |
| `transaction_index` | `number(38,0)` | Transaction index in block | |
| `log_index` | `number(38,0)` | Log index (event index) | Maps to `event_index` in Bronze |
| `block_timestamp` | `timestamp_ntz` | Block timestamp (UTC) | ✅ Already in UTC |
| `contract_address` | `varchar` | Contract address | Lowercase in Bronze |
| `topics` | `varchar` | Topics as comma-separated string | **CRITICAL**: Split in Bronze to create array |
| `data` | `varchar` | Event data (hex encoded) | |
| `id` | `varchar` | Goldsky internal ID | Not used in Bronze+ |

#### Key Observations

- **Topics Format**: **CRITICAL** - Provided as comma-separated string (e.g., `"0xabc,0xdef,0x123"`)
  - **Must split in Bronze**: Use `split_part(topics, ',', 1)`, `split_part(topics, ',', 2)`, etc.
  - **Build array**: `ARRAY_COMPACT(ARRAY_CONSTRUCT(split_part(topics, ',', 1), split_part(topics, ',', 2), ...))`
  - **Reference**: See `bronze_abstract_events.sql` for implementation
- **No Transaction Addresses**: **GOLDSKY-SPECIFIC** - Goldsky does NOT provide `tx_from_address` or `tx_to_address` in logs
  - **Must join to transactions in Silver layer** to enrich events (Goldsky only)
  - **Provider Comparison**:
    - **Goldsky**: No tx addresses in logs → Join in Silver
    - **Dune**: Provides `TX_FROM_HEX`/`TX_TO_HEX` in RAW logs → Rename to `tx_*` in Bronze, no Silver join
    - **Flipside**: Provides `origin_from_address`/`origin_to_address` in RAW → Rename to `tx_*` in Bronze, no Silver join
- **Contract Address Variance**: Some Goldsky chains may use `contract_address`, others may use `address` - use `coalesce(contract_address, address)`
- **log_index → event_index**: Rename in Bronze for standardization

### Traces Table Schema

**Source Table:** `LANDING_DATABASE.PROD_LANDING.raw_{chain}_traces_parquet`

**Note:** Traces table may NOT be available for all Goldsky chains. Verify availability before implementation.

#### Expected Columns (if available)

| Column Name | Data Type | Description | Notes |
|------------|-----------|-------------|-------|
| `transaction_hash` | `varchar` | Transaction hash | |
| `block_hash` | `varchar` | Block hash | |
| `block_number` | `number(38,0)` | Block number | |
| `transaction_index` | `number(38,0)` | Transaction index | |
| `trace_id` | `varchar` | Trace ID | |
| `block_timestamp` | `timestamp_ntz` | Block timestamp | ✅ Already in UTC |
| `from_address` | `varchar` | Trace sender | Lowercase in Bronze |
| `to_address` | `varchar` | Trace recipient | Lowercase in Bronze |
| `value` | `varchar` | Trace value (string) | Convert to number in Bronze |
| `gas` | `varchar` | Gas allocated (string) | Convert to number in Bronze |
| `gas_used` | `varchar` | Gas consumed (string) | Convert to number in Bronze |
| `trace_type` | `varchar` | Trace type (string) | |
| `call_type` | `varchar` | Call type (string) | |
| `trace_address` | `varchar` | Trace address (JSON array string) | Parse in Bronze |
| `status` | `number` | Status (0 or 1) | |
| `error` | `varchar` | Error message | May be NULL |

### Common Patterns

#### Parquet Access Pattern

**Goldsky stores all columns in a JSON-like `parquet_raw` column. Access pattern:**
```sql
parquet_raw:column_name::type
```

**Example:**
```sql
-- RAW layer extraction
parquet_raw:transaction_hash::varchar(16777216) as transaction_hash,
parquet_raw:block_number::number(38,0) as block_number,
parquet_raw:gas_price::varchar(16777216) as gas_price  -- Keep as string in RAW
```

#### Hex String to Number Conversion

**Goldsky provides many numeric fields as strings that may be hex (with 0x prefix) OR decimal. Use robust conversion:**

```sql
-- Pattern for hex-aware conversion
coalesce(
    case
        when field is null or trim(field) = '' then null
        when upper(trim(field)) like '0X%' then try_to_number(trim(field), 16)
        else try_cast(trim(field) as number)
    end,
    0
)::number(38,0) as field_name
```

**Reference**: See `bronze_abstract_blocks.sql` for complete implementation examples.

#### Topics Array Construction

**Goldsky provides topics as comma-separated string. Split in Bronze:**

```sql
-- Split comma-separated topics string into array
ARRAY_COMPACT(ARRAY_CONSTRUCT(
    split_part(re.topics, ',', 1),
    split_part(re.topics, ',', 2),
    split_part(re.topics, ',', 3),
    split_part(re.topics, ',', 4)
))::variant as topics,

-- Extract individual topics
nullif(split_part(re.topics, ',', 1), '')::varchar(16777216) as topic_0,
nullif(split_part(re.topics, ',', 2), '')::varchar(16777216) as topic_1,
nullif(split_part(re.topics, ',', 3), '')::varchar(16777216) as topic_2,
nullif(split_part(re.topics, ',', 4), '')::varchar(16777216) as topic_3
```

**Reference**: See `bronze_abstract_events.sql` for complete implementation.

#### L1/L2 Field Handling

**For L2 chains, extract L1 fee fields. For L1 chains, set to NULL:**

```sql
-- L1 fee (direct column)
try_to_number(nullif(trim(rt.receipt_l1_fee), ''))::float as l1_fee,  -- L2: populated, L1: NULL

-- L1 transaction metadata (JSON VARIANT)
object_construct(
    'l1_gas_used', try_to_number(nullif(trim(rt.receipt_l1_gas_used), '')),
    'l1_gas_price', try_to_number(nullif(trim(rt.receipt_l1_gas_price), '')),
    'l1_fee_scalar', try_to_number(nullif(trim(rt.receipt_l1_fee_scalar), '')),
    -- ... other L1 fields
)::variant as l1_transaction_metadata  -- L2: populated, L1: NULL
```

**Reference**: See `bronze_abstract_transactions.sql` for L2 implementation example.

---

## Key Goldsky-Specific Considerations

### 1. **Data Format Differences**

#### **Parquet Access Pattern**
- **Goldsky Format**: All columns stored in `parquet_raw` JSON-like column
- **Access**: `parquet_raw:column_name::type`
- **Action**: Extract in RAW layer, keep column names AS-IS

#### **String Numeric Fields**
- **Goldsky Format**: Many numeric fields provided as VARCHAR strings
- **Conversion Required**: Hex strings (with 0x prefix) OR decimal strings
- **Action**: Use robust hex-aware conversion in Bronze: `case when field like '0x%' then try_to_number(field, 16) else try_cast(field as number) end`

#### **Gas Price Format**
- **Goldsky**: Provides gas prices in **Wei** (as string)
- **Flipside**: Provides gas prices in **Gwei**
- **Action**: Convert string to float in Bronze, no scaling needed (already in Wei)

#### **Value Format**
- **Goldsky Format**: Transaction value as string (hex with 0x prefix OR decimal)
- **Standardized Format** (to match Flipside):
  - `value`: FLOAT (native token units, e.g., `0.00461302`)
  - `value_precise_raw`: Numeric string in Wei (e.g., `"4613020000000000"`)
  - `value_precise`: Numeric string in native token units (e.g., `"0.00461302"`)

**Conversion Logic:**
```sql
-- Convert string (hex or decimal) to numeric (handles both)
(coalesce(
    try_to_number(nullif(trim(rt.value), ''), 16),  -- Try hex first
    try_to_number(nullif(trim(rt.value), ''))  -- Fallback to decimal
)::float / 1e18)::float as value,

-- value_precise_raw: Numeric string in Wei
coalesce(
    try_to_number(nullif(trim(rt.value), ''), 16)::varchar,
    try_to_number(nullif(trim(rt.value), ''))::varchar,
    '0'
) as value_precise_raw,
```

**Reference**: See `bronze_abstract_transactions.sql` lines 47-62 for complete implementation example.

#### **Topics Format**
- **Goldsky Format**: Comma-separated string (e.g., `"0xabc,0xdef,0x123"`)
- **Standardized Format**: VARIANT array of topics + individual topic columns
- **Action**: Split comma-separated string in Bronze using `split_part()`

#### **Transaction Addresses in Events** (Provider-Dependent)
- **Goldsky**: Does NOT provide `tx_from_address` or `tx_to_address` in logs
  - **Action**: Join events to transactions in Silver layer to enrich with transaction addresses
- **Dune**: Provides `TX_FROM_HEX` and `TX_TO_HEX` directly in RAW logs
  - **Action**: Rename to `tx_from_address`/`tx_to_address` in Bronze, NO Silver join needed
- **Flipside**: Provides `origin_from_address` and `origin_to_address` in RAW
  - **Action**: Rename to `tx_from_address`/`tx_to_address` in Bronze, NO Silver join needed

### 2. **Column Naming Differences**

Goldsky uses standard column names (unlike Dune's uppercase with reserved keywords). Key mappings:

| Goldsky Column | Standardized Column | Notes |
|----------------|---------------------|-------|
| `transaction_hash` | `transaction_hash` | Lowercase in Bronze |
| `log_index` | `event_index` | Standardized naming |
| `contract_address` | `contract_address` | Lowercase in Bronze |

### 3. **L1/L2 Field Differentiation**

Goldsky provides L2-specific fields in transactions table. For L2 chains:
- Extract `receipt_l1_fee` as direct column
- Extract other L1 fields into `l1_transaction_metadata` VARIANT JSON object
- For L1 chains: Set both to NULL

**Reference Pattern:**
```sql
-- L2 chains (Abstract example)
try_to_number(nullif(trim(rt.receipt_l1_fee), ''))::float as l1_fee,
object_construct(
    'l1_gas_used', try_to_number(nullif(trim(rt.receipt_l1_gas_used), '')),
    'l1_gas_price', try_to_number(nullif(trim(rt.receipt_l1_gas_price), '')),
    -- ... other L1 fields
)::variant as l1_transaction_metadata

-- L1 chains (Ethereum/Kaia pattern)
null::float as l1_fee,
null::variant as l1_transaction_metadata
```

### 4. **Missing Fields (NULL Padding)**

Goldsky does NOT provide some fields that other providers have:
- **Signature fields**: `r`, `s`, `v`, `y_parity` → NULL pad in Bronze
- **Access list**: `access_list`, `authorization_list` → NULL pad in Bronze
- **Builder enrichment**: `builder_name`, `builder_censors`, etc. → NULL pad in Silver
- **Some block fields**: `receipts_root`, `transactions_root`, `withdrawals`, etc. → NULL pad in Bronze

---

## Migration Checklist

### Pre-Migration Setup

- [ ] **Review Legacy Flow** (if exists)
  - **CRITICAL**: For Goldsky chains, MUST review legacy implementation in `dbt/models/staging/<chain>/`
  - Identify chain-specific conditionals in macros
  - Document non-standard data flows
  - Note any business logic requirements (e.g., stablecoin premint addresses)
  - Review Goldsky-specific macros:
    - `macros/goldsky/clean_goldsky_events_v2.sql` - Goldsky events/logs processing patterns
    - `macros/goldsky/clean_goldsky_transactions.sql` - Goldsky transaction handling
    - `macros/goldsky/clean_goldsky_traces.sql` - Goldsky traces processing (if available)
  - Review general chain intricacy macros:
    - `macros/address_balances/evm_address_balances.sql` - Address balance computation patterns
    - `macros/address_balances/evm_address_credits.sql` - Credit handling (note chain exclusions)
    - `macros/address_balances/evm_address_debits.sql` - Debit handling (note chain exclusions)
    - `macros/standardization/decode_artemis_events.sql` - Event decoding patterns
  - **Note**: Stablecoin pipeline intricacies exist but not fully accounted for yet:
    - `macros/stablecoins/agg_chain_stablecoin_transfers.sql` - Contains chain-specific logic for mint/burn detection

- [ ] **Key Questions to Resolve** (Review legacy code to answer these)
  - **Chain-Specific Features**: Does the chain have any unique features (e.g., genesis transactions, special transaction types)?
    - Check legacy staging models for special handling
  - **L1 vs L2**: Is this an L1 or L2 chain? (affects l1_fee field handling)
  - **Missing Columns**: Are there any columns in the reference chain that don't exist in Goldsky?
    - Compare legacy Goldsky macros with reference chain implementation
  - **Data Quality**: Are there any known data quality issues in Goldsky for this chain?
    - Review legacy code comments and conditional logic
  - **Business Logic**: Are there any chain-specific business rules (e.g., stablecoin premint addresses)?
    - Check `agg_chain_stablecoin_transfers.sql` for chain-specific mint/burn logic
    - Review address exclusions in `evm_address_credits.sql` and `evm_address_debits.sql`
  - **Traces Availability**: Does Goldsky provide traces data for this chain?
    - Query `LANDING_DATABASE.PROD_LANDING` for `raw_{chain}_traces_parquet` table
    - If not available, skip traces implementation

- [ ] **Dimension Table Setup**
  - Add chain to `gold_chains_metadata` seed file (`chains_seed.csv`)
  - Verify `artemis_chain_id` and `chain_id_number` (EIP-155 format, stored as VARCHAR)
  - Confirm `coingecko_id`, `gas_token_symbol`, `gas_token_coingecko_id`, and other metadata
  - For L2 chains: Populate `settlement_chain_id`, `tech_stack`, `da_layer`
  - Run `dbt seed --select chains_seed` to populate seed table
  - Run `dbt run --select +gold_chains_metadata` to build dimension table
  - **Reference**: See `DIM_CHAINS_SETUP.md` for detailed setup instructions

- [ ] **Sample Data Review**
  - Obtain sample data from Goldsky parquet tables for all available tables (blocks, transactions, logs, traces if available)
  - Query `raw_{chain}_blocks_parquet` (LIMIT 1000)
  - Query `raw_{chain}_transactions_parquet` (LIMIT 1000)
  - Query `raw_{chain}_logs_parquet` (LIMIT 1000)
  - Query `raw_{chain}_traces_parquet` (LIMIT 1000) - if available
  - Review column types and formats
  - **CRITICAL**: Check nonce field format (hex with 0x prefix, hex without 0x, or numeric)
  - **CRITICAL**: Check value field format (hex with 0x prefix or decimal string)
  - Identify any missing columns compared to reference chain
  - Document Goldsky-specific patterns (parquet access, topics format, etc.)

### RAW Layer Implementation

- [ ] **Source Definition**
  - Create `{chain}_sources.yml` in `raw/` directory
  - Define Goldsky database (`LANDING_DATABASE`), schema (`PROD_LANDING`), and tables
  - Document source descriptions and parquet access pattern
  - **Reference**: See `nextgen_dbt/models/chains/evm/abstract/goldsky/raw/abstract_sources.yml`

- [ ] **RAW Models**
  - Create `raw_{chain}_blocks.sql`
  - Create `raw_{chain}_transactions.sql`
  - Create `raw_{chain}_events.sql` (maps to Goldsky `logs` table)
  - Create `raw_{chain}_traces.sql` (if traces table exists)
  - For each model:
    - Extract all columns using `parquet_raw:column_name::type` pattern
    - Keep source column names AS-IS (NO renames)
    - Type cast for schema enforcement only
    - Use `build_date_cte_filter` with 5-day lookback
    - Use `test_mode_filter` (14-day default)
    - Set `lookback_days` variable at top of file
    - No data transformations (AS-IS extraction only)
  - **Reference**: See `raw_abstract_*.sql` files in `nextgen_dbt/models/chains/evm/abstract/goldsky/raw/` for complete examples

- [ ] **Schema Documentation**
  - Create `schema.yml` documenting RAW layer columns
  - Note Goldsky column names (not standardized names yet)
  - Document parquet access pattern

### BRONZE Layer Implementation

- [ ] **Schema Alignment**
  - Map all Goldsky columns to standardized schema
  - Reference Ethereum Bronze schema as template
  - Ensure column order matches reference chain
  - **Reference**: See `bronze_abstract_*.sql` files for Goldsky-specific column mapping examples

- [ ] **Transformations**
  - Address normalization: `LOWER()` all address columns
  - Hex to numeric: Robust conversion handling both hex (0x prefix) and decimal strings
  - **Nonce conversion (blocks)**: **CRITICAL** - Convert hex string to `number(38,0)`
    - Pattern: `case when nonce like '0x%' then try_to_number(nonce, 16) else try_cast(nonce as number) end`
  - Topics array construction: Split comma-separated string → VARIANT array
  - Transaction fee computation: `gas_used * effective_gas_price / 1e18`
  - Transaction status conversion: String '0'/'1' → boolean
  - **L1/L2 fields**: Extract `l1_fee` and `l1_transaction_metadata` for L2 chains, NULL for L1
  - **Reference**: See `bronze_abstract_transactions.sql` for complete transformation examples

- [ ] **Chain Metadata**
  - Join to `gold_chains_metadata` (aliased as `chains`) to get `artemis_chain_id` and `vm_type`
  - Use `chain = '<chain_name>'` filter with `is_current = true`
  - Cross join for all rows
  - **Reference Pattern**:
    ```sql
    chain_assignment as (
        select
            chain,
            artemis_chain_id,
            vm_type
        from {{ ref("gold_chains_metadata") }}
        where chain = '<chain_name>'
            and is_current = true
    )
    ```

- [ ] **Row Hashing**
  - Compute `source_row_hash` using MD5
  - Include mutable/correctable fields only
  - Exclude immutable fields (block_number, transaction_hash, etc.)
  - Exclude metadata fields (ingested_at, updated_at, etc.)
  - **Reference**: See `bronze_abstract_transactions.sql` for example hash computation logic

- [ ] **Incremental Logic**
  - Use `build_hash_based_filter` for change detection
  - Use `build_date_cte_filter` for date-based filtering (3-day lookback)

- [ ] **Null Padding**
  - Add null columns for missing fields (signature fields, access_list, builder enrichment, etc.)
  - Match reference chain schema exactly

### SILVER Layer Implementation

- [ ] **Schema Standardization**
  - Select from Bronze (minimal transformations)
  - **Important**: Only preserve `bronze_source_row_hash` if Silver layer enriches/transforms mutable row content
    - If Silver is a simple pass-through (SELECT * from Bronze), use Bronze's `source_row_hash` directly
    - If Silver adds computed fields or enriches data that changes mutable content, preserve Bronze hash and recompute Silver hash
  - Recompute `source_row_hash` only if mutable content changed
  - Ensure exact column order matches reference chain
  - **Reference**: See `silver_abstract_transactions.sql` (simple pass-through) vs `silver_abstract_events.sql` (enrichment with tx addresses) for examples

- [ ] **Event Enrichment** (Provider-Dependent)
  - **GOLDSKY-SPECIFIC**: Goldsky does NOT provide transaction addresses in logs
    - Join events to `silver_{chain}_transactions` to enrich with:
      - `tx_from_address` (transaction from_address)
      - `tx_to_address` (transaction to_address)
    - Recompute hash to include new enrichment fields
    - **Reference**: See `silver_abstract_events.sql` for Goldsky implementation
  - **FLIPSIDE**: Provides `origin_from_address`/`origin_to_address` in RAW
    - Rename to `tx_from_address`/`tx_to_address` in Bronze (NO Silver join needed)
    - Silver is simple pass-through from Bronze
    - **Reference**: See `bronze_ethereum_events.sql` and `silver_ethereum_events.sql`
  - **DUNE**: Provides `TX_FROM_HEX`/`TX_TO_HEX` in RAW logs
    - Rename to `tx_from_address`/`tx_to_address` in Bronze (NO Silver join needed)
    - Silver is simple pass-through from Bronze
    - **Reference**: See `bronze_kaia_events.sql` and `silver_kaia_events.sql`

- [ ] **Builder Enrichment**
  - Add builder columns if applicable (usually NULL for L2 chains)
  - Carry forward from Bronze if already added

- [ ] **Computed Metrics**
  - Add any chain-specific computed metrics (e.g., `block_burn`)

### GOLD Layer Implementation

- [ ] **Incremental Table Creation**
  - Create incremental tables (merge strategy) over Silver tables
  - Simple `SELECT *` or explicit column selection
  - No transformations
  - **Note**: Gold layer should use `materialized="incremental"` with `incremental_strategy="merge"` for consistency with other chains

### Unified EVM Layer Integration (Config-Driven)

**The unified EVM layer is config-driven via `dbt_project.yml` — no SQL file edits required.**

The `build_evm_union_all_sql` macro (in `macros/sql_operations/build_evm_union_all_sql.sql`) automatically generates UNION ALL statements for all chains configured in `vars.evm_chains`.

- [ ] **Update `dbt_project.yml`**
  - Add chain to `evm_chains` variable with name, provider, enabled, and fact_types
  - Add materialization config under `models.nextgen_dbt.chains.evm.<chain>.<provider>`

- [ ] **Schema Verification**
  - Verify Gold column order matches other chains exactly
  - Run UNION ALL compatibility test

- [ ] **Schema Verification**
  - Ensure all columns match between chains (column order, names, types)
  - Verify data types are identical (especially FLOAT vs VARCHAR for numeric fields)
  - **CRITICAL**: Check numeric fields (nonce, gas_used, gas_limit, base_fee_per_gas, etc.) are properly converted from hex/decimal strings to numbers in Bronze layer
  - Test UNION ALL with small dataset first using direct SQL query
  - **Reference**: Use schema validation query template from `nextgen_dbt/documentation/migration_validation_reports/SCHEMA_VALIDATION.sql` for comprehensive type checking

### Testing

- [ ] **Test Mode Execution**
  - Run with `--vars '{"test_mode": true}'` (14-day default)
  - Verify all layers build successfully
  - Check row counts are reasonable

- [ ] **Full Refresh Test**
  - Run full refresh with test mode on
  - Use `+chains.evm.<chain>.*` selector to include all upstreams
  - Verify incremental logic works correctly
  - **Also test unified layer**: Run `+core.evm.*` to verify cross-chain UNION operations and downstream outputs work correctly

- [ ] **Schema Validation**
  - Compare column types between chains in unified layer
  - Verify no type mismatches in UNION operations
  - Check for any hex strings being used as numbers

---

## Common Issues and Solutions

### Issue 1: Hex String Type Mismatch in UNION

**Symptom**: Error "Numeric value '0x0000000000000000' is not recognized"

**Cause**: Numeric fields (nonce, gas_used, etc.) are hex strings but not properly converted to numbers

**Solution**: Use robust hex-aware conversion in Bronze:
```sql
-- Pattern for hex-aware conversion (handles both hex with 0x prefix and decimal)
coalesce(
    case
        when rb.nonce is null or trim(rb.nonce) = '' then null
        when upper(trim(rb.nonce)) like '0X%' then try_to_number(trim(rb.nonce), 16)
        else try_cast(trim(rb.nonce) as number)
    end,
    0
)::number(38,0) as nonce
```

**Reference**: See `bronze_abstract_blocks.sql` lines 92-99 for complete implementation.

### Issue 2: Gas Price Conversion

**Symptom**: Gas prices are too large or too small compared to reference chain

**Cause**: Goldsky provides gas prices in Wei (as string), but code tries to convert from Gwei

**Solution**: Convert string to float in Bronze, no scaling needed:
```sql
try_to_number(nullif(trim(rt.gas_price), ''))::float as gas_price  -- Already in Wei, no conversion
```

### Issue 3: Missing Transaction Addresses in Events

**Symptom**: `tx_from_address` and `tx_to_address` are null in events

**Cause**: Goldsky does NOT provide transaction addresses in logs (unlike Dune)

**Solution**: Join events to transactions in Silver layer:
```sql
-- Silver layer: Join to transactions for enrichment
select
    -- ... event columns ...
    lower(t.from_address) as tx_from_address,
    lower(t.to_address) as tx_to_address,
    -- ...
from bronze_{chain}_events e
left join silver_{chain}_transactions t
    on e.transaction_hash = t.transaction_hash
    and e.block_number = t.block_number
```

**Reference**: See `silver_abstract_events.sql` for implementation.

### Issue 4: Topics Array Construction

**Symptom**: Topics are comma-separated string, not array

**Cause**: Goldsky provides topics as comma-separated string, not array

**Solution**: Split comma-separated string in Bronze:
```sql
-- Split comma-separated topics into array
ARRAY_COMPACT(ARRAY_CONSTRUCT(
    split_part(re.topics, ',', 1),
    split_part(re.topics, ',', 2),
    split_part(re.topics, ',', 3),
    split_part(re.topics, ',', 4)
))::variant as topics
```

**Reference**: See `bronze_abstract_events.sql` lines 65-75 for complete implementation.

### Issue 5: Value Field Conversion

**Symptom**: Value field conversion fails or produces incorrect results

**Cause**: Goldsky provides value as string that may be hex (0x prefix) OR decimal

**Solution**: Use dual fallback conversion:
```sql
-- Convert value (hex OR decimal string) to number
(coalesce(
    try_to_number(nullif(trim(rt.value), ''), 16),  -- Try hex first
    try_to_number(nullif(trim(rt.value), ''))  -- Fallback to decimal
)::float / 1e18)::float as value
```

**Reference**: See `bronze_abstract_transactions.sql` lines 47-50 for complete implementation.

---

## Goldsky Characteristics

**Purpose:** Document characteristics and patterns specific to Goldsky as a data provider (vs Flipside/Dune)

**Scope:** Applies to all Goldsky-provided EVM chains

### Overview

Goldsky provides blockchain data in parquet format with a unique access pattern. This section documents Goldsky-specific characteristics that simplify or complicate the migration compared to other providers.

### Available in Goldsky (Advantages)

#### 1. Gas Prices in Wei (Already Correct Scale)

**Goldsky Format:** Gas prices provided in Wei (1e18) as string

**Benefit:**
- ✅ No Gwei-to-Wei conversion needed (unlike Flipside which provides in Gwei)
- ✅ Already in correct scale, just need string-to-float conversion
- ✅ Consistent with blockchain native format (Wei)

**Comparison:**
- **Flipside (Ethereum):** Provides in Gwei (1e9), converts to Wei in Bronze: `gas_price * 1e9`
- **Goldsky (All Chains):** Provides in Wei (1e18) as string, convert: `try_to_number(gas_price)::float` (no scaling)

**Impact:**
- Simpler Bronze layer implementation (no gas price scale conversion)
- Only conversion needed: String to float (no multiplication by 1e9)

#### 2. Timestamps Already in UTC

**Goldsky Format:** All timestamps provided as `timestamp_ntz` in UTC

**Benefit:**
- ✅ No timezone conversion needed (unlike Dune which uses America/Los_Angeles)
- ✅ Can use timestamps directly: `block_timestamp::timestamp_ntz as block_timestamp`

**Comparison:**
- **Dune:** Requires `CONVERT_TIMEZONE('America/Los_Angeles', 'UTC', BLOCK_TIME)`
- **Goldsky:** Use directly: `block_timestamp::timestamp_ntz` (already UTC)

**Impact:**
- One less transformation step in Bronze layer

#### 3. Standard Column Naming

**Goldsky Format:** Uses standard lowercase column names (no reserved keywords)

**Benefit:**
- ✅ No need to quote reserved keywords (unlike Dune's `FROM`, `TO`, `TYPE`)
- ✅ Standard SQL-friendly names: `transaction_hash`, `from_address`, `to_address`

**Comparison:**
- **Dune:** Uses reserved keywords (`FROM`, `TO`) requiring quotes: `"FROM"`, `"TO"`
- **Goldsky:** Standard names: `from_address`, `to_address` (no quotes needed)

**Impact:**
- Simpler RAW layer SQL (no quoted identifiers)

### Challenges in Goldsky (Complications)

#### 1. Parquet Access Pattern

**Goldsky Format:** All columns stored in `parquet_raw` JSON-like column

**Challenge:**
- ⚠️ Requires `parquet_raw:column_name::type` access pattern
- ⚠️ Must explicitly extract all columns (cannot use `SELECT *`)

**Impact:**
- More verbose RAW layer (explicit column extraction required)
- Must know all column names upfront

**Mitigation:**
- Extract sample data first to identify all columns
- Reference existing Goldsky implementations for column lists

#### 2. String Numeric Fields with Hex/Decimal Variance

**Goldsky Format:** Many numeric fields provided as VARCHAR strings, may be hex (0x prefix) OR decimal

**Challenge:**
- ⚠️ Must handle both hex strings (with 0x prefix) and decimal strings
- ⚠️ Cannot use simple `try_cast()` for all fields (fails on hex strings)

**Impact:**
- More complex conversion logic in Bronze layer
- Must check for hex prefix before conversion

**Solution Pattern:**
```sql
-- Robust hex-aware conversion
coalesce(
    case
        when field is null or trim(field) = '' then null
        when upper(trim(field)) like '0X%' then try_to_number(trim(field), 16)
        else try_cast(trim(field) as number)
    end,
    0
)::number(38,0) as field_name
```

#### 3. Topics as Comma-Separated String

**Goldsky Format:** Topics provided as comma-separated string (e.g., `"0xabc,0xdef,0x123"`)

**Challenge:**
- ⚠️ Must split comma-separated string to create array
- ⚠️ Must extract individual topics manually

**Comparison:**
- **Dune:** Provides individual topic columns (`TOPIC0_HEX`, `TOPIC1_HEX`, etc.)
- **Flipside:** Provides individual topic columns (`topic_0`, `topic_1`, etc.)
- **Goldsky:** Provides comma-separated string → must split

**Impact:**
- Additional processing step in Bronze layer
- Must use `split_part()` or similar functions

**Solution Pattern:**
```sql
-- Split comma-separated topics
split_part(re.topics, ',', 1) as topic_0,
split_part(re.topics, ',', 2) as topic_1,
-- ...

-- Build array
ARRAY_COMPACT(ARRAY_CONSTRUCT(
    split_part(re.topics, ',', 1),
    split_part(re.topics, ',', 2),
    split_part(re.topics, ',', 3),
    split_part(re.topics, ',', 4)
))::variant as topics
```

#### 4. No Transaction Addresses in Events

**Goldsky Format:** Events/logs table does NOT include transaction sender/recipient addresses

**Challenge:**
- ⚠️ Must join events to transactions in Silver layer to enrich with `tx_from_address`, `tx_to_address`
- ⚠️ Adds join overhead (unlike Dune and Flipside which provide these directly or in RAW)

**Provider Comparison:**
- **Goldsky:** Does NOT provide tx addresses in logs → Must join in Silver layer
- **Dune:** Provides `TX_FROM_HEX` and `TX_TO_HEX` directly in RAW logs → Rename to `tx_*` in Bronze, NO Silver join needed
- **Flipside:** Provides `origin_from_address` and `origin_to_address` in RAW → Rename to `tx_*` in Bronze, NO Silver join needed

**Impact:**
- **Goldsky Only**: Additional join in Silver layer events model
- **Goldsky Only**: Must recompute hash to include enrichment fields
- **Dune/Flipside**: Simple pass-through in Silver (no join, no hash recomputation)

**Solution Pattern (Goldsky Only):**
```sql
-- Silver layer: Join to transactions (GOLDSKY ONLY)
select
    -- ... event columns ...
    lower(t.from_address) as tx_from_address,
    lower(t.to_address) as tx_to_address,
    md5(concat_ws('|',
        e.source_row_hash,
        coalesce(lower(t.from_address), ''),
        coalesce(lower(t.to_address), '')
    )) as source_row_hash  -- Recomputed
from bronze_{chain}_events e
inner join silver_{chain}_transactions t
    on e.transaction_hash = t.transaction_hash
    and e.block_number = t.block_number
```

**Dune/Flipside Pattern (No Join):**
```sql
-- Silver layer: Simple pass-through (DUNE/FLIPSIDE)
select
    -- ... all columns ...
    tx_from_address,  -- Already in Bronze
    tx_to_address,  -- Already in Bronze
    source_row_hash  -- Already includes tx addresses
from bronze_{chain}_events
-- NO JOIN needed!
```

#### 5. Missing Signature Fields

**Goldsky Format:** Does NOT provide transaction signature fields (r, s, v, y_parity)

**Challenge:**
- ⚠️ Must NULL pad signature fields for schema compatibility
- ⚠️ Cannot verify transaction signatures or recover signer addresses

**Comparison:**
- **Flipside (Ethereum):** Provides r, s, v, y_parity fields
- **Dune/Goldsky:** Do NOT provide signature fields

**Impact:**
- Schema padding required (NULL values)
- Downstream models requiring signature verification will fail for Goldsky chains

**Solution:**
- NULL pad in Bronze: `null::varchar(16777216) as r, null::varchar(16777216) as s, null::number(38,0) as v, null::number(38,0) as y_parity`

#### 6. Missing Access List Fields

**Goldsky Format:** Does NOT provide `access_list` or `authorization_list` fields

**Challenge:**
- ⚠️ Must NULL pad these fields for schema compatibility

**Comparison:**
- **Flipside (Ethereum):** Provides `access_list` (EIP-2930)
- **Dune:** Provides `access_list`
- **Goldsky:** Does NOT provide `access_list` or `authorization_list`

**Solution:**
- NULL pad in Bronze: `null::variant as access_list, null::variant as authorization_list`

### Implementation Impact

#### RAW Layer

**RAW: Extract from parquet (no transformations):**
```sql
-- RAW: Extract columns from parquet_raw JSON column
select
    parquet_raw:transaction_hash::varchar(16777216) as transaction_hash,
    parquet_raw:block_number::number(38,0) as block_number,
    parquet_raw:gas_price::varchar(16777216) as gas_price,  -- Keep as string in RAW
    parquet_raw:block_timestamp::timestamp_ntz as block_timestamp,  -- Already UTC
    -- ... all other columns from parquet_raw
from {{ source("PROD_LANDING", "raw_{chain}_transactions_parquet") }}
```

**Note:** RAW layer does NOT apply transformations. All transformations happen in Bronze.

#### Bronze Layer

**Bronze: Map and transform (schema alignment):**
```sql
-- Map Goldsky columns to standardized schema with transformations
block_timestamp::timestamp_ntz as block_timestamp,  -- ✅ Already UTC, use directly
block_timestamp::date as block_date,  -- Compute block_date for clustering
lower(rt.from_address)::varchar(16777216) as from_address,  -- ✅ Normalize addresses
lower(rt.to_address)::varchar(16777216) as to_address,

-- Robust hex-aware numeric conversion
coalesce(
    case
        when rt.gas_price is null or trim(rt.gas_price) = '' then null
        when upper(trim(rt.gas_price)) like '0X%' then try_to_number(trim(rt.gas_price), 16)
        else try_cast(trim(rt.gas_price) as number)
    end,
    0
)::float as gas_price,  -- ✅ Already in Wei, just convert string to float

-- Topics: Split comma-separated string
split_part(re.topics, ',', 1) as topic_0,
ARRAY_COMPACT(ARRAY_CONSTRUCT(
    split_part(re.topics, ',', 1),
    split_part(re.topics, ',', 2),
    split_part(re.topics, ',', 3),
    split_part(re.topics, ',', 4)
))::variant as topics
```

#### Silver Layer

**Event Enrichment: Provider-Based Pattern**

**GOLDSKY (Join Required):**
```sql
-- JOIN REQUIRED: Goldsky doesn't provide tx addresses in logs
-- Example: Abstract
select
    -- ... event columns ...
    lower(t.from_address) as tx_from_address,  -- From join
    lower(t.to_address) as tx_to_address,  -- From join
    md5(concat_ws('|',
        e.source_row_hash,  -- Existing hash
        coalesce(lower(t.from_address), ''),  -- New enrichment
        coalesce(lower(t.to_address), '')  -- New enrichment
    )) as source_row_hash  -- Recomputed
from bronze_{chain}_events e
inner join silver_{chain}_transactions t  -- JOIN REQUIRED for Goldsky
    on e.transaction_hash = t.transaction_hash
    and e.block_number = t.block_number
```

**DUNE (No Join Needed):**
```sql
-- Dune Silver: Simple pass-through - addresses already in Bronze
-- Example: Kaia
select
    block_number,
    block_timestamp,
    -- ... other columns ...
    tx_from_address,  -- ✅ Already in Bronze (from Dune RAW logs)
    tx_to_address,  -- ✅ Already in Bronze (from Dune RAW logs)
    source_row_hash  -- ✅ Already includes tx addresses (from Bronze)
from bronze_{chain}_events e
-- NO JOIN to transactions! Addresses provided in RAW logs.
```

**FLIPSIDE (No Join Needed):**
```sql
-- Flipside Silver: Simple pass-through - addresses already in Bronze
-- Example: Ethereum
select
    block_number,
    block_timestamp,
    -- ... other columns ...
    tx_from_address,  -- ✅ Already in Bronze (renamed from origin_from_address)
    tx_to_address,  -- ✅ Already in Bronze (renamed from origin_to_address)
    source_row_hash  -- ✅ Already includes tx addresses (from Bronze)
from bronze_{chain}_events e
-- NO JOIN to transactions! Addresses provided in RAW data.
```

### Performance Considerations

1. **Parquet Extraction Overhead**: Extracting from `parquet_raw` JSON column adds minimal overhead, but all columns must be explicitly listed
2. **Join in Silver**: Event enrichment requires join to transactions (unlike Dune), adding join overhead
3. **Hex String Conversion**: Hex-aware conversion logic adds CPU overhead but is necessary for correctness

### Schema Alignment

**Important:** Even though Goldsky has different access patterns, the final Silver schema must still match Ethereum's Silver schema exactly. The difference is:
- **Ethereum:** Direct column access, enriches events in Silver (joins to transactions)
- **Goldsky Chains:** Parquet extraction in RAW, enriches events in Silver (joins to transactions - same as Ethereum)

**Result:** Same schema, similar implementation pattern to Ethereum (both require event enrichment joins).

---

## Schema Alignment Requirements

### Critical Alignment Points

1. **Column Order**: Must match reference chain exactly (enables `SELECT *` in UNION)
2. **Data Types**: Must match exactly (FLOAT vs NUMBER vs VARCHAR)
3. **Nullability**: Must match (NULL vs NOT NULL)
4. **Column Names**: Must match exactly (case-sensitive)

### Silver Layer Alignment Checklist

Use the reference chain's Silver schema as the source of truth. For each table (blocks, events, transactions, traces):

- [ ] Column order matches exactly
- [ ] Data types match exactly
- [ ] Nullability matches
- [ ] Column names match (case-sensitive)
- [ ] Computed columns match (if applicable)

---

## Incremental Strategy

### RAW Layer
- **Strategy**: Date-based incremental with 5-day lookback
- **Filter**: `build_date_cte_filter(date_column='block_timestamp', lookback_days=5)`
- **Test Mode**: `test_mode_filter(timestamp_column='block_timestamp')` (14-day default)

### BRONZE Layer
- **Strategy**: Hash-based incremental with date-based pre-filtering
- **Pre-filter**: `build_date_cte_filter(date_column='block_timestamp', lookback_days=3)`
- **Change Detection**: `build_hash_based_filter('transaction_hash', hash_column='source_row_hash')`

### SILVER Layer
- **Strategy**: Hash-based incremental with date-based pre-filtering
- **Pre-filter**: `build_date_cte_filter(date_column='block_date', lookback_days=3)`
- **Change Detection**: `build_hash_based_filter(['transaction_hash', 'event_index'], hash_column='source_row_hash')`

### GOLD Layer
- **Strategy**: Incremental (merge strategy)

### Unified EVM Layer
- **Strategy**: Chain-aware hash-based incremental
- **Filter**: `build_chain_date_cte_filter(...)` for each chain
- **Lookback**: 3 days

---

## Testing Strategy

### Phase 1: Test Mode (14 days)
```bash
dbt run --select +chains.evm.<chain>.* --vars '{"test_mode": true}'
```

### Phase 2: Full Refresh with Test Mode
```bash
dbt run --select +chains.evm.<chain>.* --full-refresh --vars '{"test_mode": true}'
```

### Phase 3: Incremental Test
```bash
dbt run --select +chains.evm.<chain>.* --vars '{"test_mode": true}'
```

### Phase 4: Schema Validation

**Schema Comparison Query:**
```sql
-- Compare column types between chains (Gold layer)
WITH chain_cols AS (
    SELECT 
        column_name,
        data_type,
        numeric_precision,
        numeric_scale,
        ordinal_position
    FROM INFORMATION_SCHEMA.COLUMNS
    WHERE table_catalog = 'GOLD'
        AND table_schema = '<YOUR_CHAIN>'
        AND table_name = 'FACT_TRANSACTIONS'
),
ethereum_cols AS (
    SELECT 
        column_name,
        data_type,
        numeric_precision,
        numeric_scale,
        ordinal_position
    FROM INFORMATION_SCHEMA.COLUMNS
    WHERE table_catalog = 'GOLD'
        AND table_schema = 'ETHEREUM'
        AND table_name = 'FACT_TRANSACTIONS'
)
SELECT 
    COALESCE(c.column_name, e.column_name) as column_name,
    c.data_type as your_chain_type,
    e.data_type as ethereum_type,
    CASE 
        WHEN c.data_type = e.data_type 
            AND COALESCE(c.numeric_precision, 0) = COALESCE(e.numeric_precision, 0)
            AND COALESCE(c.numeric_scale, 0) = COALESCE(e.numeric_scale, 0)
        THEN 'MATCH' 
        ELSE 'MISMATCH' 
    END as status
FROM chain_cols c
FULL OUTER JOIN ethereum_cols e
    ON c.column_name = e.column_name
ORDER BY COALESCE(c.ordinal_position, e.ordinal_position);
```

**Direct UNION ALL Test:**
```sql
-- Direct UNION ALL test to verify schema compatibility
SELECT * FROM GOLD.ETHEREUM.fact_transactions
UNION ALL
SELECT * FROM GOLD.<YOUR_CHAIN>.fact_transactions
LIMIT 100;
```

**Reference**: See `nextgen_dbt/documentation/migration_validation_reports/SCHEMA_VALIDATION.sql` for a comprehensive schema validation query template.

---

## File Structure

```
nextgen_dbt/models/chains/evm/<chain>/goldsky/
├── raw/
│   ├── <chain>_sources.yml
│   ├── raw_<chain>_blocks.sql
│   ├── raw_<chain>_transactions.sql
│   ├── raw_<chain>_events.sql
│   ├── raw_<chain>_traces.sql (if available)
│   └── schema.yml
├── bronze/
│   ├── bronze_<chain>_blocks.sql
│   ├── bronze_<chain>_transactions.sql
│   ├── bronze_<chain>_events.sql
│   ├── bronze_<chain>_traces.sql (if available)
│   └── schema.yml
├── silver/
│   ├── silver_<chain>_blocks.sql
│   ├── silver_<chain>_transactions.sql
│   ├── silver_<chain>_events.sql
│   ├── silver_<chain>_traces.sql (if available)
│   └── schema.yml
├── gold/
│   ├── gold_<chain>_blocks.sql
│   ├── gold_<chain>_transactions.sql
│   ├── gold_<chain>_events.sql
│   ├── gold_<chain>_traces.sql (if available)
│   └── schema.yml
└── development_assets/
    ├── <chain>_SPECIFIC_CONDITIONALS.md (if chain has unique patterns)
    ├── LEGACY_FLOW_SUMMARY.md (if legacy implementation exists)
    └── sample_data/
        ├── raw_<chain>_blocks_parquet_sample.csv
        ├── raw_<chain>_transactions_parquet_sample.csv
        ├── raw_<chain>_logs_parquet_sample.csv
        └── raw_<chain>_traces_parquet_sample.csv (if available)
```

---

## Next Steps

After completing the migration:

1. **Documentation**: Update chain-specific documentation
2. **Testing**: Run full test suite
3. **Validation**: Compare metrics with legacy flow (if exists)
4. **Monitoring**: Set up data quality checks
5. **Optimization**: Review query performance and clustering

---

## Reference Materials

### Implementation Examples
- **Ethereum Implementation**: `nextgen_dbt/models/chains/evm/ethereum/flipside/` (reference implementation for Flipside)
- **Kaia Implementation**: `nextgen_dbt/models/chains/evm/kaia/dune/` (reference implementation for Dune)
- **Abstract Implementation**: `nextgen_dbt/models/chains/evm/abstract/goldsky/` (example Goldsky migration)

### Documentation
- **Dune Chain Migration Guide**: `documentation/agents/DUNE_CHAIN_MIGRATION_GUIDE.md` - For comparison with Dune patterns
- **Goldsky Schema Reference**: See "Goldsky Schema Reference" section in this guide - Complete Goldsky table schemas
- **Goldsky Characteristics**: See "Goldsky Characteristics" section in this guide - Goldsky-specific advantages and challenges
- **Macro Reference**: See `overview/MACROS.md` for incremental filter macros
- **Silver Schema Alignment**: `documentation/overview/SCHEMA_REFERENCE.md` - Schema alignment checklist
- **gold_chains_metadata Setup**: `documentation/agents/DIM_CHAINS_SETUP.md` - Adding chains to dimension table (aliased as `chains`)
- **Architecture Overview**: See `overview/ARCHITECTURE.md` for provider standardization patterns

### Legacy Code Review
- **Legacy Staging**: `dbt/models/staging/<chain>/` - Review for chain-specific patterns
- **Goldsky Macros**: `macros/goldsky/clean_goldsky_events_v2.sql`, `macros/goldsky/clean_goldsky_transactions.sql`, `macros/goldsky/clean_goldsky_traces.sql`
- **Chain Intricacies**: `macros/address_balances/`, `macros/standardization/decode_artemis_events.sql`
- **Stablecoin Logic**: `macros/stablecoins/agg_chain_stablecoin_transfers.sql` (chain-specific mint/burn logic)

---

*This guide is a living document. Update it as new patterns and solutions are discovered during migrations.*

