# Dune Chain Migration Guide

## Overview

This guide provides a comprehensive overview of migrating a blockchain from Dune Analytics into the nextgen_dbt multi-chain data pipeline. The migration process transforms raw Dune data through a layered architecture (RAW → BRONZE → SILVER → GOLD) to produce standardized, chain-agnostic analytics tables.

---

## Migration Architecture

### Layer Responsibilities

The migration follows a strict layered architecture with clear responsibilities:

#### **RAW Layer**
- **Purpose**: Select all columns AS-IS from Dune source
- **Responsibilities**:
  - Explicit column listing with type casting (for type safety, NOT data transformation)
  - Incremental loading with date-based filtering
  - Test mode filtering (14-day default)
  - No data transformations (no LOWER(), no CONVERT_TIMEZONE(), no value conversions)
- **Output**: Raw Dune data with enforced schema contract

#### **BRONZE Layer**
- **Purpose**: Schema alignment, transformations, and enrichment
- **Responsibilities**:
  - Map Dune columns to standardized schema
  - Address normalization (LOWER() all address columns)
  - Hex string to numeric conversions (VALUE_BINARY → numeric string)
  - **Nonce conversion (blocks)**: **CRITICAL - Dune provides NONCE as hex string WITHOUT 0x prefix**
    - Use: `try_to_number(rb.NONCE, 16)::number(38,0) as nonce`
    - **Must convert to number** to match unified schema (Ethereum/Kaia pattern)
    - **Reference**: See `bronze_kaia_blocks.sql` line 58 for implementation
  - Timezone conversions (Dune timezone → UTC)
  - Gas price handling (Dune provides in Wei, no conversion needed)
  - Transaction fee computation
  - Chain metadata enrichment (artemis_chain_id, vm_type from gold_chains_metadata)
  - Row hash computation for incremental efficiency
- **Output**: Standardized schema aligned with reference chain (e.g., Ethereum)

#### **SILVER Layer**
- **Purpose**: Final schema standardization and builder enrichment
- **Responsibilities**:
  - Select from Bronze (minimal transformations)
  - Preserve Bronze hash for lineage tracking
  - Recompute Silver hash if needed
  - Builder enrichment (if applicable)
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

## Dune Schema Reference

**Purpose:** Complete reference for Dune Analytics table schemas used in EVM chain migrations. This section summarizes the column structures from sample CSV files to help analysts understand Dune's data format.

**Source:** Sample CSV files from `nextgen_dbt/models/chains/evm/kaia/dune/development_assets/`

### Overview

Dune Analytics provides blockchain data in a consistent schema across EVM chains. This section describes the standard column structures for:
- **Blocks** (`blocks` table)
- **Transactions** (`transactions` table)
- **Logs/Events** (`logs` table)
- **Traces** (`traces` table)

**Note:** Column names are case-sensitive and use uppercase (e.g., `BLOCK_TIME`, `TX_HASH_HEX`).

### Blocks Table Schema

**Source Table:** `zksync_dune.<chain>.blocks`

#### Columns

| Column Name | Data Type | Description | Notes |
|------------|-----------|-------------|-------|
| `TIME` | `timestamp_ntz` | Block timestamp (America/Los_Angeles timezone) | Convert to UTC in Bronze |
| `NUMBER` | `number(38,0)` | Block number | Primary key |
| `GAS_LIMIT` | `number(38,0)` | Maximum gas allowed per block | |
| `GAS_USED` | `number(38,0)` | Total gas consumed in block | |
| `DIFFICULTY` | `number(38,0)` | Mining difficulty | |
| `TOTAL_DIFFICULTY` | `number(38,0)` | Cumulative difficulty | |
| `SIZE` | `number(38,0)` | Block size in bytes | |
| `BASE_FEE_PER_GAS` | `number(38,0)` | Base fee per gas (in Wei) | |
| `HASH` | `varchar` | Block hash (uppercase hex) | |
| `HASH_HEX` | `varchar` | Block hash (lowercase hex with 0x prefix) | Use this in Bronze |
| `PARENT_HASH` | `varchar` | Parent block hash (uppercase hex) | |
| `PARENT_HASH_HEX` | `varchar` | Parent block hash (lowercase hex with 0x prefix) | Use this in Bronze |
| `MINER` | `varchar` | Miner address (uppercase hex) | |
| `MINER_HEX` | `varchar` | Miner address (lowercase hex with 0x prefix) | Use this in Bronze |
| `NONCE` | `varchar` | Block nonce (hex string WITHOUT 0x prefix, e.g., `0000000000000000`) | **CRITICAL**: Convert to `number(38,0)` in Bronze using `try_to_number(NONCE, 16)` |
| `NONCE_HEX` | `varchar` | Block nonce (lowercase hex with 0x prefix) | Not used (use NONCE instead) |
| `STATE_ROOT` | `varchar` | State root (uppercase hex) | |
| `STATE_ROOT_HEX` | `varchar` | State root (lowercase hex with 0x prefix) | Use this in Bronze |
| `TRANSACTIONS_ROOT` | `varchar` | Transactions root (uppercase hex) | |
| `TRANSACTIONS_ROOT_HEX` | `varchar` | Transactions root (lowercase hex with 0x prefix) | Use this in Bronze |
| `RECEIPTS_ROOT` | `varchar` | Receipts root (uppercase hex) | |
| `RECEIPTS_ROOT_HEX` | `varchar` | Receipts root (lowercase hex with 0x prefix) | Use this in Bronze |
| `DATE` | `date` | Block date (computed from TIME) | ✅ **Dune Simplification**: Pre-computed! |

#### Key Observations

- **Hex Columns**: Dune provides both uppercase (no prefix) and lowercase (with `0x` prefix) versions
- **Use `*_HEX` columns**: Always use the `*_HEX` columns (lowercase with 0x prefix) in Bronze for consistency
- **NONCE**: **CRITICAL** - Provided as hex string WITHOUT 0x prefix (e.g., `0000000000000000`)
  - **Must convert to `number(38,0)`** in Bronze using `try_to_number(NONCE, 16)`
  - **Pattern differs from Goldsky** (which has 0x prefix) and Flipside (which is already numeric)
  - **Reference**: See `bronze_kaia_blocks.sql` line 58 for implementation
- **DATE**: Pre-computed by Dune (simplification vs Flipside)

### Transactions Table Schema

**Source Table:** `zksync_dune.<chain>.transactions`

#### Columns

| Column Name | Data Type | Description | Notes |
|------------|-----------|-------------|-------|
| `BLOCK_TIME` | `timestamp_ntz` | Transaction timestamp (America/Los_Angeles timezone) | Convert to UTC in Bronze |
| `BLOCK_NUMBER` | `number(38,0)` | Block number containing transaction | |
| `VALUE` | `varchar` | Transaction value in **scientific notation** (e.g., `1.5e+20`) | ⚠️ **Not precise** - use `VALUE_BINARY` |
| `VALUE_BINARY` | `varchar` | Transaction value as **hex string** (no 0x prefix, e.g., `00000000000000000000000000000000000000000000000340AAD21B3B700000`) | ✅ **Use this for precise values** |
| `GAS_LIMIT` | `number(38,0)` | Maximum gas allowed | |
| `GAS_PRICE` | `number(38,0)` | Gas price **in Wei** (1e18) | ✅ **Dune Simplification**: Already in Wei! |
| `GAS_PRICE_BINARY` | `varchar` | Gas price as hex string | |
| `GAS_USED` | `number(38,0)` | Gas consumed | |
| `FEE_PAYER` | `varchar` | Fee payer address (uppercase hex) | |
| `FEE_PAYER_HEX` | `varchar` | Fee payer address (lowercase hex with 0x prefix) | |
| `MAX_FEE_PER_GAS` | `number(38,0)` | Max fee per gas (EIP-1559, in Wei) | May be null |
| `MAX_PRIORITY_FEE_PER_GAS` | `number(38,0)` | Max priority fee per gas (EIP-1559, in Wei) | May be null |
| `PRIORITY_FEE_PER_GAS` | `number(38,0)` | Priority fee per gas (in Wei) | |
| `NONCE` | `number(38,0)` | Transaction nonce | ✅ **Already numeric** (unlike blocks) |
| `INDEX` | `number(38,0)` | Transaction index in block | Maps to `transaction_index` |
| `SUCCESS` | `boolean` | Transaction success status | |
| `FROM` | `varchar` | Sender address (uppercase hex) | ⚠️ **Reserved keyword** - quote in SQL |
| `FROM_HEX` | `varchar` | Sender address (lowercase hex with 0x prefix) | ✅ **Use this in Bronze** |
| `TO` | `varchar` | Recipient address (uppercase hex) | ⚠️ **Reserved keyword** - quote in SQL |
| `TO_HEX` | `varchar` | Recipient address (lowercase hex with 0x prefix) | ✅ **Use this in Bronze** |
| `BLOCK_HASH` | `varchar` | Block hash (uppercase hex) | |
| `BLOCK_HASH_HEX` | `varchar` | Block hash (lowercase hex with 0x prefix) | |
| `DATA` | `varchar` | Transaction input data (uppercase hex) | |
| `DATA_HEX` | `varchar` | Transaction input data (lowercase hex with 0x prefix) | ✅ **Use this in Bronze** |
| `HASH` | `varchar` | Transaction hash (uppercase hex) | |
| `HASH_HEX` | `varchar` | Transaction hash (lowercase hex with 0x prefix) | ✅ **Use this in Bronze** |
| `TYPE` | `varchar` | Transaction type as **string** (e.g., `TxTypeLegacyTransaction`, `TxTypeEthereumAccessList`, `TxTypeEthereumDynamicFee`) | ⚠️ **Must parse to numeric** in Bronze |
| `ACCESS_LIST` | `variant` | EIP-2930 access list | May be null |
| `CHAIN_ID` | `varchar` | Chain ID as hex string (e.g., `0x2019` for Kaia) | Keep as varchar in RAW |
| `BLOCK_DATE` | `date` | Block date (computed from BLOCK_TIME) | ✅ **Dune Simplification**: Pre-computed! |

#### Key Observations

- **VALUE vs VALUE_BINARY**: Always use `VALUE_BINARY` (hex) for precise values, not `VALUE` (scientific notation)
- **Gas Prices**: Already in Wei (no conversion needed, unlike Flipside which provides in Gwei)
- **Reserved Keywords**: `FROM` and `TO` must be quoted in SQL: `"FROM"`, `"TO"`
- **Transaction Types**: Provided as strings, must be parsed to numeric (0, 1, 2) in Bronze
- **NONCE**: Already numeric (unlike blocks which are hex strings)
- **CHAIN_ID**: Provided as hex string, keep as varchar in RAW

### Logs/Events Table Schema

**Source Table:** `zksync_dune.<chain>.logs`

**Note:** Dune calls this `logs`, but it's equivalent to `events` in other providers.

#### Columns

| Column Name | Data Type | Description | Notes |
|------------|-----------|-------------|-------|
| `BLOCK_TIME` | `timestamp_ntz` | Block timestamp (America/Los_Angeles timezone) | Convert to UTC in Bronze |
| `BLOCK_NUMBER` | `number(38,0)` | Block number | |
| `BLOCK_HASH` | `varchar` | Block hash (uppercase hex) | |
| `BLOCK_HASH_HEX` | `varchar` | Block hash (lowercase hex with 0x prefix) | |
| `CONTRACT_ADDRESS` | `varchar` | Contract address (uppercase hex) | |
| `CONTRACT_ADDRESS_HEX` | `varchar` | Contract address (lowercase hex with 0x prefix) | ✅ **Use this in Bronze** |
| `TOPIC0` | `varchar` | First topic (uppercase hex) | |
| `TOPIC0_HEX` | `varchar` | First topic (lowercase hex with 0x prefix) | ✅ **Use this in Bronze** |
| `TOPIC1` | `varchar` | Second topic (uppercase hex) | May be null |
| `TOPIC1_HEX` | `varchar` | Second topic (lowercase hex with 0x prefix) | May be null, use this in Bronze |
| `TOPIC2` | `varchar` | Third topic (uppercase hex) | May be null |
| `TOPIC2_HEX` | `varchar` | Third topic (lowercase hex with 0x prefix) | May be null, use this in Bronze |
| `TOPIC3` | `varchar` | Fourth topic (uppercase hex) | May be null |
| `TOPIC3_HEX` | `varchar` | Fourth topic (lowercase hex with 0x prefix) | May be null, use this in Bronze |
| `DATA` | `varchar` | Event data (uppercase hex) | |
| `DATA_HEX` | `varchar` | Event data (lowercase hex with 0x prefix) | ✅ **Use this in Bronze** |
| `TX_HASH` | `varchar` | Transaction hash (uppercase hex) | |
| `TX_HASH_HEX` | `varchar` | Transaction hash (lowercase hex with 0x prefix) | ✅ **Use this in Bronze** |
| `INDEX` | `number(38,0)` | Event index (log index) | Maps to `event_index` |
| `TX_INDEX` | `number(38,0)` | Transaction index in block | Maps to `transaction_index` |
| `BLOCK_DATE` | `date` | Block date (computed from BLOCK_TIME) | ✅ **Dune Simplification**: Pre-computed! |
| `TX_FROM` | `varchar` | Transaction sender (uppercase hex) | ✅ **Dune Simplification**: Directly in logs! |
| `TX_FROM_HEX` | `varchar` | Transaction sender (lowercase hex with 0x prefix) | ✅ **Dune Simplification**: Directly in logs! |
| `TX_TO` | `varchar` | Transaction recipient (uppercase hex) | ✅ **Dune Simplification**: Directly in logs! |
| `TX_TO_HEX` | `varchar` | Transaction recipient (lowercase hex with 0x prefix) | ✅ **Dune Simplification**: Directly in logs! |

#### Key Observations

- **TX_FROM_HEX and TX_TO_HEX**: ✅ **Major Simplification** - Dune provides transaction addresses directly in logs, eliminating need to join to transactions table
- **Topics**: Use `*_HEX` columns (lowercase with 0x prefix) for consistency
- **BLOCK_DATE**: Pre-computed by Dune (simplification vs Flipside)
- **Topics Array**: Build in Bronze using `ARRAY_COMPACT(ARRAY_CONSTRUCT(topic0_hex, topic1_hex, topic2_hex, topic3_hex))`

### Traces Table Schema

**Source Table:** `zksync_dune.<chain>.traces`

#### Columns

| Column Name | Data Type | Description | Notes |
|------------|-----------|-------------|-------|
| `BLOCK_TIME` | `timestamp_ntz` | Block timestamp (America/Los_Angeles timezone) | Convert to UTC in Bronze |
| `BLOCK_NUMBER` | `number(38,0)` | Block number | |
| `VALUE` | `number(38,0)` | Trace value (in Wei) | ✅ **Already numeric** |
| `VALUE_BINARY` | `varchar` | Trace value as hex string | |
| `GAS` | `number(38,0)` | Gas allocated | |
| `GAS_USED` | `number(38,0)` | Gas consumed | |
| `BLOCK_HASH` | `varchar` | Block hash (uppercase hex) | |
| `BLOCK_HASH_HEX` | `varchar` | Block hash (lowercase hex with 0x prefix) | |
| `SUCCESS` | `boolean` | Trace success status | |
| `TX_INDEX` | `number(38,0)` | Transaction index in block | Maps to `transaction_index` |
| `TX_FROM` | `varchar` | Transaction sender (uppercase hex) | |
| `TX_FROM_HEX` | `varchar` | Transaction sender (lowercase hex with 0x prefix) | |
| `TX_TO` | `varchar` | Transaction recipient (uppercase hex) | |
| `TX_TO_HEX` | `varchar` | Transaction recipient (lowercase hex with 0x prefix) | |
| `SUB_TRACES` | `number(18,0)` | Number of sub-traces | |
| `ERROR` | `varchar` | Error message (if failed) | May be null |
| `TX_SUCCESS` | `boolean` | Transaction success status | |
| `TX_HASH` | `varchar` | Transaction hash (uppercase hex) | |
| `TX_HASH_HEX` | `varchar` | Transaction hash (lowercase hex with 0x prefix) | ✅ **Use this in Bronze** |
| `FROM` | `varchar` | Trace sender (uppercase hex) | ⚠️ **Reserved keyword** - quote in SQL |
| `FROM_HEX` | `varchar` | Trace sender (lowercase hex with 0x prefix) | ✅ **Use this in Bronze** |
| `TO` | `varchar` | Trace recipient (uppercase hex) | ⚠️ **Reserved keyword** - quote in SQL |
| `TO_HEX` | `varchar` | Trace recipient (lowercase hex with 0x prefix) | ✅ **Use this in Bronze** |
| `TRACE_ADDRESS` | `varchar` | Trace address (array notation, e.g., `[0, 1, 2]`) | Used to compute `trace_index` |
| `TYPE` | `varchar` | Trace type (e.g., `CALL`, `DELEGATECALL`, `STATICCALL`, `CREATE`, etc.) | |
| `ADDRESS` | `varchar` | Contract address (uppercase hex) | |
| `ADDRESS_HEX` | `varchar` | Contract address (lowercase hex with 0x prefix) | |
| `CODE` | `varchar` | Contract code (uppercase hex) | |
| `CODE_HEX` | `varchar` | Contract code (lowercase hex with 0x prefix) | |
| `CALL_TYPE` | `varchar` | Call type (e.g., `call`, `delegatecall`, `staticcall`) | |
| `INPUT` | `varchar` | Input data (uppercase hex) | |
| `INPUT_HEX` | `varchar` | Input data (lowercase hex with 0x prefix) | ✅ **Use this in Bronze** |
| `OUTPUT` | `varchar` | Output data (uppercase hex) | |
| `OUTPUT_HEX` | `varchar` | Output data (lowercase hex with 0x prefix) | ✅ **Use this in Bronze** |
| `REFUND_ADDRESS` | `varchar` | Refund address (uppercase hex) | May be null |
| `REFUND_ADDRESS_HEX` | `varchar` | Refund address (lowercase hex with 0x prefix) | May be null |
| `REVERT_REASON` | `varchar` | Revert reason (if reverted) | May be null |
| `BLOCK_DATE` | `date` | Block date (computed from BLOCK_TIME) | ✅ **Dune Simplification**: Pre-computed! |

#### Key Observations

- **TX_FROM_HEX and TX_TO_HEX**: ✅ **Major Simplification** - Dune provides transaction addresses directly in traces, eliminating need to join to transactions table
- **TRACE_ADDRESS**: Provided as array notation string (e.g., `"[0, 1, 2]"`), used to compute `trace_index` in Bronze
- **VALUE**: Already numeric (unlike transactions which may be hex)
- **Reserved Keywords**: `FROM` and `TO` must be quoted in SQL
- **BLOCK_DATE**: Pre-computed by Dune (simplification vs Flipside)

### Common Patterns

#### Hex Column Naming

Dune provides two versions of hex columns:
- **Uppercase** (no prefix): `HASH`, `FROM`, `TO`
- **Lowercase with 0x prefix** (suffix `_HEX`): `HASH_HEX`, `FROM_HEX`, `TO_HEX`

**Best Practice:** Always use `*_HEX` columns (lowercase with 0x prefix) in Bronze for consistency.

#### Timezone Handling

All timestamp columns (`TIME`, `BLOCK_TIME`) are in `America/Los_Angeles` timezone. Convert to UTC in Bronze:
```sql
CONVERT_TIMEZONE('America/Los_Angeles', 'UTC', BLOCK_TIME)::timestamp_ntz(9) as block_timestamp
```

#### Date Columns

Dune provides pre-computed `DATE` or `BLOCK_DATE` columns. Use these directly:
```sql
BLOCK_DATE::date as block_date  -- No computation needed!
```

#### Reserved Keywords

Columns `FROM` and `TO` are SQL reserved keywords. Quote them in RAW layer:
```sql
"FROM"::varchar(16777216) as "FROM",
"TO"::varchar(16777216) as "TO",
```

Then map to standardized names in Bronze:
```sql
lower(rt.FROM_HEX)::varchar(16777216) as from_address,
lower(rt.TO_HEX)::varchar(16777216) as to_address,
```

---

## Key Dune-Specific Considerations

### 1. **Data Format Differences**

#### **Value Fields**
- **Dune Format**: 
  - `VALUE`: Scientific notation (e.g., `1.5e+20`)
  - `VALUE_BINARY`: Hex string without `0x` prefix (e.g., `00000000000000000000000000000000000000000000000340AAD21B3B700000`)
- **Standardized Format** (to match Flipside):
  - `value`: FLOAT (native token units, e.g., `0.00461302`)
  - `value_precise_raw`: Numeric string in Wei (e.g., `"4613020000000000"`)
  - `value_precise`: Numeric string in native token units (e.g., `"0.00461302"`)

**Conversion Logic**:
```sql
-- Convert hex VALUE_BINARY to numeric string (matches Flipside format)
coalesce(
    try_to_number('0x' || nullif(trim(rt.VALUE_BINARY), ''), 16)::varchar,
    '0'
) as value_precise_raw,  -- Numeric string in Wei

-- Convert to native token units
coalesce(
    (try_to_number('0x' || nullif(trim(rt.VALUE_BINARY), ''), 16)::float / 1e18)::varchar,
    '0'
) as value_precise,  -- Numeric string in native token units
```

**Reference**: See `bronze_kaia_transactions.sql` lines 49-61 for complete implementation example.

#### **Gas Price Format**
- **Dune**: Provides gas prices in **Wei** (1e18)
- **Flipside**: Provides gas prices in **Gwei** (1e9)
- **Action**: Keep Dune gas prices AS-IS (no conversion needed in Bronze)
- **Note**: This is a critical difference - Dune data is already in Wei, so no multiplication by 1e9 is needed

#### **Date/Time Fields**
- **Dune**: Provides `BLOCK_DATE` directly in logs/events tables
- **Flipside**: Requires computation from `block_timestamp`
- **Action**: Use Dune's `BLOCK_DATE` directly (no computation needed)

#### **Transaction Addresses in Events and Traces**
- **Dune**: Provides `TX_FROM_HEX` and `TX_TO_HEX` directly in logs and traces tables
- **Flipside**: Requires join to transactions table
- **Action**: Use Dune's transaction addresses directly (no join needed in Bronze/Silver)
- **Result**: Maps to `tx_from_address` and `tx_to_address` in Bronze layer

### 2. **Column Naming Differences**

Dune uses different column names than Flipside. Key mappings:

| Dune Column | Standardized Column | Notes |
|------------|---------------------|-------|
| `HASH_HEX` | `transaction_hash` | Lowercase in Bronze |
| `FROM_HEX` | `from_address` | Lowercase in Bronze |
| `TO_HEX` | `to_address` | Lowercase in Bronze |
| `INDEX` | `transaction_index` | Standardized naming |
| `TX_HASH_HEX` | `transaction_hash` | In events/traces |
| `TX_POSITION` | `transaction_index` | In events/traces |
| `TRACE_ADDRESS` | `identifier` | In traces (computed as trace_index) |

### 3. **Reserved Keywords**

Dune uses some reserved SQL keywords as column names:
- `FROM` → Use `"FROM"` (quoted) in RAW, map to `from_address` in Bronze
- `TO` → Use `"TO"` (quoted) in RAW, map to `to_address` in Bronze
- `TYPE` → Use `"TYPE"` (quoted) in RAW, map to `tx_type` in Bronze

### 4. **Transaction Type Parsing**

Dune provides transaction types as strings, not numbers:
- `'TxTypeLegacyTransaction'` → `0`
- `'TxTypeEthereumAccessList'` → `1`
- `'TxTypeEthereumDynamicFee'` → `2`

**Conversion Logic**:
```sql
case
    when rt.TYPE = 'TxTypeLegacyTransaction' then 0
    when rt.TYPE = 'TxTypeEthereumAccessList' then 1
    when rt.TYPE = 'TxTypeEthereumDynamicFee' then 2
    else null
end::number(38,0) as tx_type,
```

**Reference**: See `bronze_kaia_transactions.sql` lines 62-67 for implementation example.

---

## Migration Checklist

### Pre-Migration Setup

- [ ] **Review Legacy Flow** (if exists)
  - **CRITICAL**: For Dune chains, MUST review legacy implementation in `dbt/models/staging/<chain>/`
  - Identify chain-specific conditionals in macros
  - Document non-standard data flows
  - Note any business logic requirements (e.g., stablecoin premint addresses)
  - **Reference Example**: See `nextgen_dbt/models/chains/evm/kaia/dune/development_assets/KAIA_SPECIFIC_CONDITIONALS.md` for an example of how to analyze and document chain-specific conditionals
  - Review Dune-specific macros:
    - `macros/dune/clean_dune_events.sql` - Dune events/logs processing patterns
    - `macros/dune/clean_dune_evm_native_token_transfers.sql` - Dune native transfer handling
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
  - **Missing Columns**: Are there any columns in the reference chain that don't exist in Dune?
    - Compare legacy Dune macros with reference chain implementation
  - **Data Quality**: Are there any known data quality issues in Dune for this chain?
    - Review legacy code comments and conditional logic
  - **Business Logic**: Are there any chain-specific business rules (e.g., stablecoin premint addresses)?
    - Check `agg_chain_stablecoin_transfers.sql` for chain-specific mint/burn logic
    - Review address exclusions in `evm_address_credits.sql` and `evm_address_debits.sql`
  - **Performance**: Are there any performance considerations (e.g., large table sizes, clustering needs)?
    - Review legacy incremental strategies and filtering patterns

- [ ] **Dimension Table Setup**
  - Add chain to `gold_chains_metadata` seed file (`chains_seed.csv`)
  - Verify `artemis_chain_id` and `chain_id_number` (EIP-155 format, stored as VARCHAR)
  - Confirm `coingecko_id`, `gas_token_symbol`, `gas_token_coingecko_id`, and other metadata
  - For L2 chains: Populate `settlement_chain_id`, `tech_stack`, `da_layer`
  - Run `dbt seed --select chains_seed` to populate seed table
  - Run `dbt run --select +gold_chains_metadata` to build dimension table
  - **Reference**: See `DIM_CHAINS_SETUP.md` for detailed setup instructions

- [ ] **Sample Data Review**
  - Obtain sample CSV files from Dune for all tables (blocks, transactions, logs, traces)
  - Review column types and formats
  - Identify any missing columns compared to reference chain
  - Document Dune-specific simplifications (BLOCK_DATE, TX_FROM_HEX, TX_TO_HEX)

### RAW Layer Implementation

- [ ] **Source Definition**
  - Create `sources.yml` in `raw/` directory
  - Define Dune database, schema, and tables
  - Document source descriptions

- [ ] **RAW Models**
  - Create `raw_<chain>_blocks.sql`
  - Create `raw_<chain>_transactions.sql`
  - Create `raw_<chain>_events.sql` (maps to Dune `logs` table)
  - Create `raw_<chain>_traces.sql`
  - For each model:
    - List all columns explicitly with type casting
    - Use `build_date_cte_filter` with 5-day lookback
    - Use `test_mode_filter` (14-day default)
    - Set `lookback_days` variable at top of file
    - No data transformations (AS-IS selection)
  - **Reference**: See `raw_kaia_*.sql` files in `nextgen_dbt/models/chains/evm/kaia/dune/raw/` for complete examples

- [ ] **Schema Documentation**
  - Create `schema.yml` documenting RAW layer columns
  - Note Dune column names (not standardized names yet)

### BRONZE Layer Implementation

- [ ] **Schema Alignment**
  - Map all Dune columns to standardized schema
  - Reference Ethereum Bronze schema as template
  - Ensure column order matches reference chain
  - **Reference**: See `bronze_kaia_*.sql` files for Dune-specific column mapping examples

- [ ] **Transformations**
  - Address normalization: `LOWER()` all address columns
  - Timezone conversion: `CONVERT_TIMEZONE('America/Los_Angeles', 'UTC', ...)`
  - Hex to numeric: Convert `VALUE_BINARY` to numeric strings
  - Transaction type parsing: Convert string types to numeric
  - Transaction fee computation: `gas_used * effective_gas_price / 1e18`
  - Cumulative gas used: Window function computation
  - **Reference**: See `bronze_kaia_transactions.sql` for complete transformation examples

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
  - **Reference**: See `bronze_kaia_transactions.sql` for example hash computation logic

- [ ] **Incremental Logic**
  - Use `build_hash_based_filter` for change detection
  - Use `build_date_cte_filter` for date-based filtering (3-day lookback)

- [ ] **Null Padding**
  - Add null columns for missing fields (e.g., EIP-4844 fields if not applicable)
  - Match reference chain schema exactly

### SILVER Layer Implementation

- [ ] **Schema Standardization**
  - Select from Bronze (minimal transformations)
  - **Important**: Only preserve `bronze_source_row_hash` if Silver layer enriches/transforms mutable row content
    - If Silver is a simple pass-through (SELECT * from Bronze), use Bronze's `source_row_hash` directly
    - If Silver adds computed fields or enriches data that changes mutable content, preserve Bronze hash and recompute Silver hash
  - Recompute `source_row_hash` only if mutable content changed
  - Ensure exact column order matches reference chain
  - **Reference**: See `silver_kaia_transactions.sql` (simple pass-through) vs `silver_kaia_events.sql` (enrichment with tx addresses) for examples

- [ ] **Builder Enrichment**
  - Add builder columns if applicable (null for most chains)
  - Carry forward from Bronze if already added

- [ ] **Computed Metrics**
  - Add any chain-specific computed metrics (e.g., `block_burn`)

### GOLD Layer Implementation

- [ ] **Incremental Table Creation**
  - Create incremental tables (merge strategy) over Silver tables
  - Simple `SELECT *` or explicit column selection
  - No transformations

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
  - **CRITICAL**: Check numeric fields (nonce, gas_used, gas_limit, base_fee_per_gas, etc.) are properly converted from hex strings to numbers in Bronze layer
  - Test UNION ALL with small dataset first using direct SQL query
  - **Reference**: Use schema validation query template from `nextgen_dbt/models/chains/evm/abstract/goldsky/development_assets/SCHEMA_VALIDATION.sql` for comprehensive type checking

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

**Symptom**: Error "Numeric value '00000000000000000000000000000000000000000000000340AAD21B3B700000' is not recognized"

**Cause**: `value_precise_raw` contains hex strings in Dune chain but numeric strings in reference chain (Flipside)

**Solution**: Convert hex `VALUE_BINARY` to numeric string in Bronze:
```sql
-- Convert hex to numeric string (matches Flipside format)
coalesce(
    try_to_number('0x' || nullif(trim(rt.VALUE_BINARY), ''), 16)::varchar,
    '0'
) as value_precise_raw,
```

**Reference**: See `bronze_kaia_transactions.sql` lines 53-61 for complete implementation.

### Issue 2: Gas Price Conversion

**Symptom**: Gas prices are too large or too small compared to reference chain

**Cause**: Dune provides gas prices in Wei, but code tries to convert from Gwei

**Solution**: Keep Dune gas prices AS-IS (no conversion needed):
```sql
rt.GAS_PRICE::float as gas_price,  -- Already in Wei, no conversion
```

### Issue 3: Missing Transaction Addresses in Events

**Symptom**: `tx_from_address` and `tx_to_address` are null in events

**Cause**: Not leveraging Dune's direct provision of these fields

**Solution**: Use Dune's `TX_FROM_HEX` and `TX_TO_HEX` directly:
```sql
lower(rt.TX_FROM_HEX)::varchar(16777216) as tx_from_address,
lower(rt.TX_TO_HEX)::varchar(16777216) as tx_to_address,
```

### Issue 4: Transaction Type Parsing

**Symptom**: `tx_type` is null or incorrect

**Cause**: Dune provides string types, not numeric

**Solution**: Parse string types to numeric:
```sql
case
    when rt.TYPE = 'TxTypeLegacyTransaction' then 0
    when rt.TYPE = 'TxTypeEthereumAccessList' then 1
    when rt.TYPE = 'TxTypeEthereumDynamicFee' then 2
    else null
end::number(38,0) as tx_type,
```

### Issue 5: Reserved Keyword Columns

**Symptom**: SQL syntax errors with `FROM` or `TO` columns

**Cause**: Dune uses reserved SQL keywords as column names

**Solution**: Quote reserved keywords in RAW layer:
```sql
"FROM"::varchar(16777216) as "FROM",
"TO"::varchar(16777216) as "TO",
```

---

## Dune Simplifications

**Purpose:** Document simplifications available when using Dune as the data provider (vs Flipside)

**Scope:** Applies to all Dune-provided EVM chains

### Overview

Dune's logs table includes additional columns that are not available in Flipside's event logs. This significantly simplifies Bronze and Silver layer implementations for all Dune-provided chains.

### Available in Dune (Not in Flipside)

#### 1. Gas Prices in Wei (1e18)

**Dune Format:** Gas prices provided in Wei (1e18) directly

**Benefit:**
- ✅ No conversion needed in Bronze layer (unlike Flipside which provides in Gwei)
- ✅ Keep gas prices in Wei throughout the pipeline
- ✅ Only divide by 1e18 when computing `tx_fee` to convert from Wei to native token units

**Comparison:**
- **Flipside (Ethereum):** Provides in Gwei (1e9), converts to Wei in Bronze: `gas_price * 1e9`
- **Dune (All Chains):** Provides in Wei (1e18), use directly: `gas_price` (no conversion)

**Impact:**
- Simpler Bronze layer implementation (no gas price conversion)
- Consistent with blockchain native format (Wei)
- Only conversion needed: `tx_fee = gas_used * effective_gas_price / 1e18` (Wei to native token)

#### 2. `BLOCK_DATE` - Pre-computed Date

**Dune Column:** `BLOCK_DATE` (date type)

**Benefit:**
- ✅ No need to compute `block_date` from `block_timestamp` in Bronze
- ✅ Can use directly: `BLOCK_DATE::date as block_date`
- ✅ One less computation step

**Comparison:**
- **Flipside:** Must compute `block_timestamp::date as block_date` in Bronze
- **Dune:** Use `BLOCK_DATE::date as block_date` directly

#### 3. `TX_FROM`, `TX_FROM_HEX` - Transaction Sender

**Dune Columns:** `TX_FROM` (uppercase hex), `TX_FROM_HEX` (lowercase hex)

**Benefit:**
- ✅ Transaction sender address already in logs table
- ✅ No need to join to transactions table in Silver to get `tx_from_address`
- ✅ Eliminates join overhead

**Usage:**
```sql
-- RAW layer
lower(TX_FROM_HEX)::varchar(16777216) as tx_from_address

-- Bronze layer
-- Just carry forward from RAW

-- Silver layer
-- Just carry forward from Bronze (no join needed!)
```

#### 4. `TX_TO`, `TX_TO_HEX` - Transaction Recipient

**Dune Columns:** `TX_TO` (uppercase hex), `TX_TO_HEX` (lowercase hex)

**Benefit:**
- ✅ Transaction recipient address already in logs table
- ✅ No need to join to transactions table in Silver to get `tx_to_address`
- ✅ Eliminates join overhead

**Usage:**
```sql
-- RAW layer
lower(TX_TO_HEX)::varchar(16777216) as tx_to_address

-- Bronze layer
-- Just carry forward from RAW

-- Silver layer
-- Just carry forward from Bronze (no join needed!)
```

#### 5. `origin_function_signature` - NOT PROVIDED by Dune

**Dune Reality:** Dune does NOT provide `origin_function_signature` (the function signature of the top-level transaction) in logs or traces tables.

**Handling:**
- ✅ Set to NULL in Bronze layer (schema alignment)
- ✅ No join to transactions table to extract it (performance)
- ✅ Field kept for UNION ALL compatibility with Flipside chains

**Implementation:**
```sql
-- Bronze layer (events and traces)
null::varchar(16777216) as origin_function_signature,  -- Dune doesn't provide (not used in Core)
```

**Rationale:**
1. **No Core Usage**: Field not actively used in nextgen Core layer (fact_evm_decoded_events, fact_evm_token_transfers, etc.)
2. **Performance**: Eliminates unnecessary joins in Bronze layer
3. **Provider Consistency**: Only populate when provider gives it for free (Flipside provides, Dune does not)
4. **Schema Alignment**: Field kept for UNION ALL compatibility but set to NULL

**Reference:** See [ORIGIN_FUNCTION_SIGNATURE_USAGE_ANALYSIS.md](../analyses/ORIGIN_FUNCTION_SIGNATURE_USAGE_ANALYSIS.md) for detailed analysis.

### Gas Price Format: Dune vs Flipside

#### Key Difference

**Flipside (Ethereum):**
- Provides gas prices in **Gwei** (1e9)
- Bronze layer converts: `gas_price * 1e9` (Gwei → Wei)
- Example: `25 Gwei * 1e9 = 25000000000 Wei`

**Dune (All Chains):**
- Provides gas prices in **Wei** (1e18) directly
- Bronze layer: **NO CONVERSION** - use directly
- Example: `25000000000` (already in Wei)

#### Implementation

**Bronze Layer (Dune):**
```sql
-- Dune provides in Wei - keep in Wei (no conversion)
rt.GAS_PRICE::number(38,0) as gas_price,  -- Already in Wei
rt.MAX_FEE_PER_GAS::number(38,0) as max_fee_per_gas,  -- Already in Wei
coalesce(rt.MAX_FEE_PER_GAS, rt.GAS_PRICE)::number(38,0) as effective_gas_price,  -- Already in Wei

-- Only conversion: tx_fee (Wei to native token)
(gas_used * effective_gas_price / 1e18)::float as tx_fee,  -- Convert Wei to native token (KLAY)
```

**Bronze Layer (Ethereum/Flipside):**
```sql
-- Flipside provides in Gwei - convert to Wei
gas_price * 1e9 as gas_price,  -- Convert Gwei to Wei
max_fee_per_gas * 1e9 as max_fee_per_gas,  -- Convert Gwei to Wei
effective_gas_price * 1e9 as effective_gas_price,  -- Convert Gwei to Wei

-- Then compute tx_fee (Wei to native token)
(gas_used * effective_gas_price / 1e18)::float as tx_fee,  -- Convert Wei to native token (ETH)
```

### Implementation Impact

#### RAW Layer

**RAW: Select AS-IS (no transformations):**
```sql
-- RAW: Just select columns AS-IS from Dune source
select
    BLOCK_DATE,  -- ✅ Dune provides this AS-IS
    TX_FROM_HEX,  -- ✅ Dune provides this AS-IS
    TX_TO_HEX,  -- ✅ Dune provides this AS-IS
    -- ... all other columns from source
from {{ source("<CHAIN>_DUNE", "logs") }}
```

**Note:** RAW layer does NOT apply transformations. All transformations happen in Bronze.

#### Bronze Layer

**Bronze: Map and transform (schema alignment):**
```sql
-- Map Dune columns to standardized schema with transformations
BLOCK_DATE::date as block_date,  -- ✅ Use Dune's BLOCK_DATE (map in Bronze)
lower(TX_FROM_HEX)::varchar(16777216) as tx_from_address,  -- ✅ Map in Bronze with normalization
lower(TX_TO_HEX)::varchar(16777216) as tx_to_address,  -- ✅ Map in Bronze with normalization

-- Hash can include tx addresses from the start (they're in Bronze)
md5(concat_ws('|',
    coalesce(lower(e.contract_address), ''),
    coalesce(lower(e.tx_from_address), ''),  -- ✅ Include in Bronze hash (from Dune logs)
    coalesce(lower(e.tx_to_address), ''),  -- ✅ Include in Bronze hash (from Dune logs)
    coalesce(e.topic_0, ''),
    -- ... rest of hash fields
)) as source_row_hash
```

#### Silver Layer

**Dramatically Simplified:**
```sql
-- NO JOIN NEEDED! tx addresses already in Bronze
select
    -- ... all Bronze columns ...
    e.tx_to_address,  -- ✅ Already in Bronze (from Dune)
    e.tx_from_address,  -- ✅ Already in Bronze (from Dune)
    e.source_row_hash,  -- ✅ Already includes tx addresses (from Bronze)
    -- NO hash recomputation needed!
from bronze_<chain>_events e
-- NO JOIN to transactions!
```

**Comparison with Ethereum (Flipside):**
```sql
-- Ethereum Silver (requires join)
select
    -- ... columns ...
    lower(t.to_address) as tx_to_address,  -- From join
    lower(t.from_address) as tx_from_address,  -- From join
    md5(concat_ws('|',
        e.source_row_hash,  -- Existing hash
        coalesce(lower(t.to_address), ''),  -- New enrichment
        coalesce(lower(t.from_address), '')  -- New enrichment
    )) as source_row_hash  -- Recomputed
from bronze_ethereum_events e
inner join silver_ethereum_transactions t  -- JOIN REQUIRED
    on e.transaction_hash = t.transaction_hash
    and e.block_number = t.block_number
```

### Performance Benefits

1. **No Join in Silver:** Eliminates join overhead for events model
2. **Simpler Hash:** Bronze hash already includes tx addresses, no recomputation needed
3. **Faster Processing:** Fewer operations in Silver layer
4. **Less Complexity:** Simpler code, easier to maintain

### Schema Alignment

**Important:** Even though Dune provides these fields directly, the Silver schema must still match Ethereum's Silver schema exactly. The difference is:

- **Ethereum:** Enriches in Silver (joins to transactions)
- **Dune Chains:** Carries forward from Bronze (already in RAW)

**Result:** Same schema, simpler implementation!

### Validation

**Verify in RAW layer:**
```sql
-- Check that Dune provides these columns
SELECT 
    BLOCK_DATE,
    TX_FROM_HEX,
    TX_TO_HEX
FROM zksync_dune.<chain>.logs
LIMIT 1;
```

**Verify in Bronze:**
```sql
-- Check that columns are carried forward
SELECT 
    block_date,
    tx_from_address,
    tx_to_address
FROM BRONZE.<CHAIN>.bronze_<chain>_events
LIMIT 1;
```

**Verify in Silver:**
```sql
-- Check that columns match Ethereum schema
SELECT 
    tx_from_address,
    tx_to_address
FROM SILVER.<CHAIN>.silver_<chain>_events
LIMIT 1;
```

### Notes

1. **Hash Strategy:** Since tx addresses are in Bronze, the Bronze hash should include them. Silver can just carry forward the Bronze hash (no recomputation needed).

2. **Schema Consistency:** The final Silver schema must still match Ethereum exactly - same columns, same order, same types. The simplification is in how we get there, not in the final result.

3. **Other Dune Chains:** This pattern applies to all Dune-sourced chains. Check their logs table structure for similar simplifications.

**Leverage these simplifications** to reduce complexity in Bronze and Silver layers.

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
- **Filter**: `build_date_cte_filter(date_column='BLOCK_TIME', lookback_days=5)`
- **Test Mode**: `test_mode_filter(timestamp_column='BLOCK_TIME')` (14-day default)

### BRONZE Layer
- **Strategy**: Hash-based incremental with date-based pre-filtering
- **Pre-filter**: `build_date_cte_filter(date_column='BLOCK_TIME', lookback_days=3)`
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

**Reference**: See `nextgen_dbt/models/chains/evm/abstract/goldsky/development_assets/SCHEMA_VALIDATION.sql` for a comprehensive schema validation query template.

---

## File Structure

```
nextgen_dbt/models/chains/evm/<chain>/dune/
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
├── gold/
│   ├── gold_<chain>_blocks.sql
│   ├── gold_<chain>_transactions.sql
│   ├── gold_<chain>_events.sql
│   ├── gold_<chain>_traces.sql
│   └── schema.yml
└── development_assets/
    ├── <chain>_SPECIFIC_CONDITIONALS.md (if chain has unique patterns)
    ├── LEGACY_FLOW_SUMMARY.md (if legacy implementation exists)
    └── sample_data/
        ├── zksync_dune_<chain>_blocks.csv
        ├── zksync_dune_<chain>_transactions.csv
        ├── zksync_dune_<chain>_logs.csv
        └── zksync_dune_<chain>_traces.csv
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
- **Kaia Implementation**: `nextgen_dbt/models/chains/evm/kaia/dune/` (example Dune migration)

### Documentation
- **Dune Schema Reference**: See "Dune Schema Reference" section in this guide - Complete Dune table schemas
- **Dune Simplifications**: See "Dune Simplifications" section in this guide - Dune-specific advantages
- **Macro Reference**: See `overview/MACROS.md` for incremental filter macros
- **Silver Schema Alignment**: `documentation/overview/SCHEMA_REFERENCE.md` - Schema alignment checklist
- **gold_chains_metadata Setup**: `documentation/agents/DIM_CHAINS_SETUP.md` - Adding chains to dimension table (aliased as `chains`)

### Legacy Code Review
- **Legacy Staging**: `dbt/models/staging/<chain>/` - Review for chain-specific patterns
- **Dune Macros**: `macros/dune/clean_dune_events.sql`, `macros/dune/clean_dune_evm_native_token_transfers.sql`
- **Chain Intricacies**: `macros/address_balances/`, `macros/standardization/decode_artemis_events.sql`
- **Stablecoin Logic**: `macros/stablecoins/agg_chain_stablecoin_transfers.sql` (chain-specific mint/burn logic)

---

---

*This guide is a living document. Update it as new patterns and solutions are discovered during migrations.*

