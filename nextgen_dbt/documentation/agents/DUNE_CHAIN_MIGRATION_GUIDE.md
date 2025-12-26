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
  - Timezone conversions (Dune timezone → UTC)
  - Gas price handling (Dune provides in Wei, no conversion needed)
  - Transaction fee computation
  - Chain metadata enrichment (artemis_chain_id, vm_type from dim_chains)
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
- **Purpose**: Clean views over Silver for consumption
- **Responsibilities**:
  - Simple SELECT * from Silver (or explicit column selection)
  - No transformations
  - Clean abstraction for unified/OUTPUTS layers
- **Output**: Views ready for UNION ALL in unified EVM layer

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

#### **Transaction Addresses in Events**
- **Dune**: Provides `TX_FROM_HEX` and `TX_TO_HEX` directly in logs table
- **Flipside**: Requires join to transactions table
- **Action**: Use Dune's transaction addresses directly (no join needed in Bronze/Silver)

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
  - Add chain to `dim_chains` seed file
  - Verify `artemis_chain_id` and `chain_id` (EIP-155 format)
  - Confirm `coingecko_id` and other metadata
  - Run seed to populate dimension table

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
    - Use `date_based_incremental_filter` with 5-day lookback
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
  - Join to `dim_chains` to get `artemis_chain_id` and `vm_type`
  - Use `chain = '<chain_name>'` filter
  - Cross join for all rows

- [ ] **Row Hashing**
  - Compute `source_row_hash` using MD5
  - Include mutable/correctable fields only
  - Exclude immutable fields (block_number, transaction_hash, etc.)
  - Exclude metadata fields (ingested_at, updated_at, etc.)
  - **Reference**: See `bronze_kaia_transactions.sql` for example hash computation logic

- [ ] **Incremental Logic**
  - Use `hash_based_incremental_filter` for change detection
  - Use `date_based_incremental_filter` for date-based filtering (3-day lookback)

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

- [ ] **View Creation**
  - Create views over Silver tables
  - Simple `SELECT *` or explicit column selection
  - No transformations

### Unified EVM Layer Integration

- [ ] **UNION ALL Addition**
  - Add chain to `fact_evm_blocks.sql`
  - Add chain to `fact_evm_events.sql`
  - Add chain to `fact_evm_transactions.sql`
  - Add chain to `fact_evm_traces.sql`
  - Use `chain_aware_incremental_filter` macro for each UNION

- [ ] **Schema Verification**
  - Ensure all columns match between chains
  - Verify data types are identical (especially FLOAT vs VARCHAR for numeric fields)
  - Test UNION with small dataset first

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

## Dune Simplifications (Advantages)

Dune provides several simplifications compared to other providers:

1. **BLOCK_DATE in Events**: Dune provides `BLOCK_DATE` directly in logs table, eliminating need to compute from timestamp
2. **Transaction Addresses in Events**: Dune provides `TX_FROM_HEX` and `TX_TO_HEX` in logs, eliminating need to join to transactions
3. **Gas Prices in Wei**: Dune provides gas prices in Wei, eliminating need for Gwei-to-Wei conversion
4. **Consistent Schema**: Dune's schema is consistent across chains, making migrations more predictable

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
- **Filter**: `date_based_incremental_filter(date_column='BLOCK_TIME', lookback_days=5)`
- **Test Mode**: `test_mode_filter(timestamp_column='BLOCK_TIME')` (14-day default)

### BRONZE Layer
- **Strategy**: Hash-based incremental with date-based pre-filtering
- **Pre-filter**: `date_based_incremental_filter(date_column='BLOCK_TIME', lookback_days=3)`
- **Change Detection**: `hash_based_incremental_filter('transaction_hash', hash_column='source_row_hash')`

### SILVER Layer
- **Strategy**: Hash-based incremental with date-based pre-filtering
- **Pre-filter**: `date_based_incremental_filter(date_column='block_date', lookback_days=3)`
- **Change Detection**: `hash_based_incremental_filter(['transaction_hash', 'event_index'], hash_column='source_row_hash')`

### GOLD Layer
- **Strategy**: Views (no incremental needed)

### Unified EVM Layer
- **Strategy**: Chain-aware hash-based incremental
- **Filter**: `chain_aware_incremental_filter(...)` for each chain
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
```sql
-- Compare column types between chains
SELECT 
    column_name,
    data_type,
    'ethereum' as chain
FROM INFORMATION_SCHEMA.COLUMNS
WHERE table_schema = 'SILVER' AND table_name = 'FACT_TRANSACTIONS'
UNION ALL
SELECT 
    column_name,
    data_type,
    '<chain>' as chain
FROM INFORMATION_SCHEMA.COLUMNS
WHERE table_schema = 'SILVER' AND table_name = 'FACT_TRANSACTIONS';
```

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
- **Dune Schema Reference**: `documentation/agents/DUNE_SCHEMA_REFERENCE.md` - Complete Dune table schemas
- **Dune Simplifications**: `documentation/agents/DUNE_SIMPLIFICATIONS.md` - Dune-specific advantages
- **RAW Layer Comparison**: `documentation/agents/RAW_LAYER_COMPARISON.md` - Flipside vs Dune RAW patterns
- **Silver Schema Alignment**: `documentation/agents/SILVER_SCHEMA_ALIGNMENT_CHECKLIST.md` - Schema alignment checklist
- **dim_chains Setup**: `documentation/agents/DIM_CHAINS_SETUP.md` - Adding chains to dimension table

### Legacy Code Review
- **Legacy Staging**: `dbt/models/staging/<chain>/` - Review for chain-specific patterns
- **Dune Macros**: `macros/dune/clean_dune_events.sql`, `macros/dune/clean_dune_evm_native_token_transfers.sql`
- **Chain Intricacies**: `macros/address_balances/`, `macros/standardization/decode_artemis_events.sql`
- **Stablecoin Logic**: `macros/stablecoins/agg_chain_stablecoin_transfers.sql` (chain-specific mint/burn logic)

---

---

*This guide is a living document. Update it as new patterns and solutions are discovered during migrations.*

