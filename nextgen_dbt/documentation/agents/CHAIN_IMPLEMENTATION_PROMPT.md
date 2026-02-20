# Chain Implementation Prompt

## Mission

You are tasked with implementing the complete NextGen DBT migration for **{CHAIN_NAME}** using the **{PROVIDER}** data provider. Your mission is to:

1. **Review the evaluation document** - Understand all chain-specific nuances and requirements
2. **Follow the provider-specific migration guide** - Apply all patterns and transformations
3. **Mirror the reference implementation exactly** - Replicate structure, naming, and patterns
4. **Implement all layers** - RAW → BRONZE → SILVER → GOLD → Unified integration
5. **Validate end-to-end** - Ensure CORE layer automatically processes the new chain

**This is an implementation task, not an evaluation task. Execute the migration following established patterns.**

---

## Prerequisites (VERIFY BEFORE STARTING)

**Required Documents and Data**:
- ✅ Evaluation document reviewed: `nextgen_dbt/documentation/analyses/{CHAIN_NAME}_{PROVIDER}_MIGRATION_EVALUATION.md`
- ✅ Chain in `gold_chains_metadata`: Verify with query below
- ✅ Sample data extracted: `development_assets/sample_data/*.csv`
- ✅ Source access verified: Can query source tables

**Verification Query**:
```sql
SELECT artemis_chain_id, chain, vm_type, chain_id_number,
       native_token_symbol, gas_token_symbol, settlement_chain_id, is_current
FROM GOLD.CHAINS_METADATA.chains
WHERE chain = '{chain_name}' AND is_current = true;
-- Expected: 1 row with is_current = true
```

**If prerequisites fail**: Stop and complete required setup first. See DIM_CHAINS_SETUP.md.

---

## Implementation Strategy

### Your Reference Implementation (Mirror This!)

**Based on Provider**:
- **Dune** → Mirror: `nextgen_dbt/models/chains/evm/kaia/dune/`
- **Goldsky** → Mirror: `nextgen_dbt/models/chains/evm/abstract/goldsky/`
- **Flipside** → Mirror: `nextgen_dbt/models/chains/evm/ethereum/flipside/`

**If Chain is L2** (regardless of provider):
- **Also Reference**: `nextgen_dbt/models/chains/evm/abstract/goldsky/` for L2 field handling (`l1_fee`, `l1_transaction_metadata`)

### Your Migration Guide (Follow This!)

**Based on Provider**:
- **Dune** → Follow: `nextgen_dbt/documentation/agents/DUNE_CHAIN_MIGRATION_GUIDE.md`
- **Goldsky** → Follow: `nextgen_dbt/documentation/agents/GOLDSKY_CHAIN_MIGRATION_GUIDE.md`
- **Flipside** → Follow: `nextgen_dbt/documentation/agents/FLIPSIDE_CHAIN_MIGRATION_GUIDE.md`

**Also Reference**:
- **Schema Alignment**: `documentation/overview/SCHEMA_REFERENCE.md` - CRITICAL for UNION ALL compatibility
- **Evaluation Findings**: Chain-specific nuances documented in evaluation

---

## STRICT Layer Rules (NON-NEGOTIABLE)

**These rules are mandatory. Violations will cause build failures and UNION ALL errors.**

### RAW Layer: Source Extraction ONLY
- ✅ **ALLOWED**: Explicit column selection, type casting, deduplication, test mode filtering
- ❌ **FORBIDDEN**: Renames, LOWER(), calculations, transformations, business logic
- **Rule**: Extract AS-IS from source. Keep column names unchanged. Type cast for schema safety only.

### BRONZE Layer: Chain-Specific Processing
- ✅ **ALLOWED**: ALL transformations (LOWER, hex conversions, renames, calculations, hashing, chain metadata)
- ❌ **FORBIDDEN**: Joins to data tables (except gold_chains_metadata for metadata)
- **Rule**: ALL business logic and transformations happen here. This is the transformation powerhouse.

### SILVER Layer: Enrichment & Standardization
- ✅ **ALLOWED**: Joins for enrichment (events → transactions), UNION operations, minimal transforms
- ❌ **FORBIDDEN**: Heavy transformations (those go in Bronze)
- **Rule**: Enrich data via joins. Finalize VM-agnostic schemas. Must match Ethereum schema EXACTLY.

### GOLD Layer: Production Incremental (Merge Strategy)
- ✅ **ALLOWED**: Thin SELECT from Silver, business logic flags, test mode filtering
- ❌ **FORBIDDEN**: Heavy transformations, joins, calculations (those go in Bronze/Silver)
- **Rule**: Clean production layer. Business flags only. Ready for UNION ALL.

---

## Implementation Command

### Target Structure

Create this exact directory structure (mirror reference implementation):

```
nextgen_dbt/models/chains/evm/{chain_name}/{provider}/
├── raw/
│   ├── {chain_name}_sources.yml
│   ├── raw_{chain_name}_blocks.sql
│   ├── raw_{chain_name}_transactions.sql
│   ├── raw_{chain_name}_events.sql
│   ├── raw_{chain_name}_traces.sql (if provider supports)
│   └── schema.yml
├── bronze/
│   ├── bronze_{chain_name}_blocks.sql
│   ├── bronze_{chain_name}_transactions.sql
│   ├── bronze_{chain_name}_events.sql
│   ├── bronze_{chain_name}_traces.sql (if provider supports)
│   └── schema.yml
├── silver/
│   ├── silver_{chain_name}_blocks.sql
│   ├── silver_{chain_name}_transactions.sql
│   ├── silver_{chain_name}_events.sql
│   ├── silver_{chain_name}_traces.sql (if provider supports)
│   └── schema.yml
├── gold/
│   ├── gold_{chain_name}_blocks.sql
│   ├── gold_{chain_name}_transactions.sql
│   ├── gold_{chain_name}_events.sql
│   ├── gold_{chain_name}_traces.sql (if provider supports)
│   └── schema.yml
└── development_assets/
    ├── sample_data/ (CSVs already here)
    └── {CHAIN_NAME}_SPECIFIC_CONDITIONALS.md (if needed)
```

---

## Layer-by-Layer Implementation

### General Approach for All Layers

**For each layer, you MUST**:
1. **Review reference implementation files** - Read the corresponding files in your reference chain
2. **Follow provider migration guide** - Apply provider-specific patterns (Dune/Goldsky/Flipside guide)
3. **Apply evaluation findings** - Incorporate chain-specific nuances from evaluation document
4. **Mirror structure exactly** - Same file names, same model names, same config structure
5. **Validate before proceeding** - Test each layer before moving to next

**DO NOT invent new patterns. Mirror existing implementations while applying provider-specific transformations.**

---

## Layer 1: RAW Layer

**Objective**: Extract all columns AS-IS from source. Type cast for schema safety. NO transformations.

**Reference Files to Mirror**:
- Source definition: `{reference_chain}/{provider}/raw/{reference_chain}_sources.yml`
- Blocks: `{reference_chain}/{provider}/raw/raw_{reference_chain}_blocks.sql`
- Transactions: `{reference_chain}/{provider}/raw/raw_{reference_chain}_transactions.sql`
- Events: `{reference_chain}/{provider}/raw/raw_{reference_chain}_events.sql`
- Traces: `{reference_chain}/{provider}/raw/raw_{reference_chain}_traces.sql`
- Schema: `{reference_chain}/{provider}/raw/schema.yml`

**Implementation Steps**:

1. **Create source definition** (`raw/{chain_name}_sources.yml`):
   - Mirror reference chain's source file structure
   - Update database, schema, and table names for your chain
   - Provider guide shows exact source locations

2. **Create RAW models** (4 files: blocks, transactions, events, traces):
   - Copy reference chain's RAW models
   - Update table names and refs to match your chain
   - Apply provider-specific column access patterns (see migration guide)
   - Keep all source column names AS-IS (no renames!)
   - Add type casting for schema safety only
   - Include deduplication `qualify row_number()` if reference uses it
   - Use 5-day lookback for incremental processing
   - Use 14-day lookback for test mode filtering

3. **Create schema.yml**:
   - Copy reference chain's schema file structure
   - Update model names to match your chain
   - Document all columns with descriptions from reference

**Key Provider Patterns** (detailed in migration guide):
- **Dune**: Quote reserved keywords (`"FROM"`, `"TO"`), use `*_HEX` columns, keep `BLOCK_TIME` as-is
- **Goldsky**: Use `parquet_raw:column::type` pattern, keep values as strings
- **Flipside**: Standard column access, keep column names as-is

**Validation**:
```bash
dbt run --select chains.evm.{chain}.raw.* --vars '{"test_mode": true}'
```

**Success Criteria**:
- [ ] All RAW models build without errors
- [ ] Row counts reasonable (query and spot-check)
- [ ] NO transformations applied (addresses still mixed case, hex strings preserved)
- [ ] Test mode limits to ~14 days of data

---

## Layer 2: BRONZE Layer

**Objective**: Apply ALL chain-specific transformations. This is the transformation powerhouse.

**Reference Files to Mirror**:
- Blocks: `{reference_chain}/{provider}/bronze/bronze_{reference_chain}_blocks.sql`
- Transactions: `{reference_chain}/{provider}/bronze/bronze_{reference_chain}_transactions.sql`
- Events: `{reference_chain}/{provider}/bronze/bronze_{reference_chain}_events.sql`
- Traces: `{reference_chain}/{provider}/bronze/bronze_{reference_chain}_traces.sql`
- Schema: `{reference_chain}/{provider}/bronze/schema.yml`

**Implementation Steps**:

1. **Copy reference BRONZE models** (4 files):
   - Start with reference chain's Bronze models as template
   - Update all refs to point to your chain's RAW models
   - Keep exact CTE structure (raw_data → chain_assignment → transformed → with_hash)

2. **Apply provider-specific transformations** (see migration guide for exact patterns):
   - **Address normalization**: `LOWER()` on ALL address columns
   - **Timezone conversion**: If Dune, convert LA → UTC
   - **Hex conversions**: Nonce, values, gas prices (provider-specific - see guide!)
   - **Column renames**: Standardize naming (e.g., `log_index` → `event_index`)
   - **Computed fields**: `block_date`, `tx_fee`, `topic_data`, `cumulative_gas_used`
   - **Transaction type parsing**: If Dune, convert string → numeric (0, 1, 2)
   - **Topics array**: If Goldsky, split comma-separated string

3. **Add chain metadata**:
   - Cross join to `gold_chains_metadata` where `chain = '{chain_name}'`
   - Injects `artemis_chain_id` and `vm_type`

4. **Compute row hash** (ONLY mutable fields):
   - Include: addresses, values, gas fields, receipt fields, status, input, topics, data
   - Exclude: block_number, block_timestamp, transaction_hash, event_index, trace_index
   - Exclude: ingested_at, updated_at, source_row_hash itself

5. **Handle L2-specific fields** (if L2 chain):
   - Add `l1_fee` and `l1_transaction_metadata` to transactions
   - See Abstract reference for exact pattern

6. **NULL pad missing fields** (for schema alignment):
   - Fields not provided by provider must be NULL (correct type!)
   - Example: Dune/Goldsky don't provide `origin_function_signature`, `r`, `s`, `v`

7. **Create schema.yml**:
   - Copy reference schema structure
   - Update model names for your chain

**Validation**:
```bash
dbt run --select chains.evm.{chain}.bronze.* --vars '{"test_mode": true}'
```

**Success Criteria**:
- [ ] All models build successfully
- [ ] Addresses are lowercase (spot-check)
- [ ] Numeric fields are proper types (not hex strings)
- [ ] `artemis_chain_id` and `vm_type` populated
- [ ] `source_row_hash` computed for all rows
- [ ] Block dates computed correctly
- [ ] Gas prices in correct units (Wei)

---

## Layer 3: SILVER Layer

**Objective**: Finalize VM-agnostic schema. Enrichment if needed. Must match Ethereum schema EXACTLY.

**Reference Files to Mirror**:
- Blocks: `{reference_chain}/{provider}/silver/silver_{reference_chain}_blocks.sql`
- Transactions: `{reference_chain}/{provider}/silver/silver_{reference_chain}_transactions.sql`
- Events: `{reference_chain}/{provider}/silver/silver_{reference_chain}_events.sql`
- Traces: `{reference_chain}/{provider}/silver/silver_{reference_chain}_traces.sql`
- Schema: `{reference_chain}/{provider}/silver/schema.yml`

**Implementation Steps**:

1. **Copy reference SILVER models** (4 files):
   - Start with reference chain's Silver models
   - Update refs to point to your chain's BRONZE models

2. **Apply provider-specific enrichment pattern**:
   - **Dune/Flipside**: Simple pass-through (tx addresses already in Bronze)
   - **Goldsky Events**: Join to transactions for tx addresses, recompute hash
   - See migration guide section "Silver Layer Patterns"

3. **Handle special cases**:
   - **Genesis transactions** (if chain has them like Ethereum): UNION bronze_transactions + bronze_genesis
   - **Block burn**: Compute in Silver as `gas_used * base_fee_per_gas`
   - **Traces identifier**: Rename `trace_address` → `identifier` (VM-agnostic)

4. **Ensure exact schema alignment**:
   - Column order MUST match Ethereum exactly
   - Data types MUST match exactly
   - Use SCHEMA_REFERENCE.md as reference

5. **Create schema.yml**:
   - Copy reference schema structure
   - Update model names for your chain

**CRITICAL - Schema Validation** (run this BEFORE proceeding!):
```sql
-- Compare your Silver transactions to Ethereum's
WITH your_cols AS (
    SELECT column_name, data_type, ordinal_position
    FROM INFORMATION_SCHEMA.COLUMNS
    WHERE table_catalog = 'SILVER'
      AND table_schema = UPPER('{chain}')
      AND table_name = 'SILVER_{CHAIN}_TRANSACTIONS'
),
eth_cols AS (
    SELECT column_name, data_type, ordinal_position
    FROM INFORMATION_SCHEMA.COLUMNS
    WHERE table_catalog = 'SILVER'
      AND table_schema = 'ETHEREUM'
      AND table_name = 'SILVER_ETHEREUM_TRANSACTIONS'
)
SELECT
    COALESCE(y.column_name, e.column_name) as column_name,
    y.ordinal_position as your_pos,
    e.ordinal_position as eth_pos,
    y.data_type as your_type,
    e.data_type as eth_type,
    CASE
        WHEN y.data_type = e.data_type AND y.ordinal_position = e.ordinal_position
        THEN '✅ MATCH' ELSE '❌ MISMATCH'
    END as status
FROM your_cols y
FULL OUTER JOIN eth_cols e ON y.column_name = e.column_name
ORDER BY COALESCE(y.ordinal_position, e.ordinal_position);
```

**Validation**:
```bash
dbt run --select chains.evm.{chain}.silver.* --vars '{"test_mode": true}'
```

**Success Criteria**:
- [ ] All models build successfully
- [ ] Schema validation query shows all ✅ MATCH (NO mismatches!)
- [ ] Enrichment complete (tx addresses in events if needed)
- [ ] Column order matches Ethereum exactly
- [ ] Data types match Ethereum exactly

**If schema validation fails**: Fix in Silver layer before proceeding. UNION ALL will fail otherwise!

---

## Layer 4: GOLD Layer

**Objective**: Production-ready incremental tables (merge strategy) with business logic flags and test mode filtering.

**Reference Files to Mirror**:
- Blocks: `{reference_chain}/{provider}/gold/gold_{reference_chain}_blocks.sql`
- Transactions: `{reference_chain}/{provider}/gold/gold_{reference_chain}_transactions.sql`
- Events: `{reference_chain}/{provider}/gold/gold_{reference_chain}_events.sql`
- Traces: `{reference_chain}/{provider}/gold/gold_{reference_chain}_traces.sql`
- Schema: `{reference_chain}/{provider}/gold/schema.yml`

**Implementation Steps**:

1. **Copy reference GOLD models** (4 files):
   - Start with reference chain's Gold models
   - Update refs to point to your chain's SILVER models
   - These should be thin SELECT statements

2. **Add business logic flags**:
   - **Transactions**: `is_gas_fee`, `is_native_transfer_from_tx`
   - **Traces**: `is_native_transfer_from_trace`
   - **Events/Blocks**: Usually just pass-through
   - Copy exact flag logic from reference implementation

3. **Add test mode filtering** (30-day window):
   - Use `test_mode_filter(timestamp_column='block_date', lookback_days=30)`
   - This limits data in development/testing

4. **Use merge strategy**:
   - Config: `incremental_strategy="merge"`
   - Efficient upserts for production tables

5. **Create schema.yml**:
   - Copy reference schema structure
   - Update model names for your chain

**Validation**:
```bash
dbt run --select chains.evm.{chain}.gold.* --vars '{"test_mode": true}'
```

**Success Criteria**:
- [ ] All models build successfully
- [ ] Business logic flags computed correctly (spot-check)
- [ ] Test mode limiting data to ~30 days
- [ ] Row counts match Silver (with test mode applied)

---

## Layer 5: Unified Integration

**Objective**: Add chain to cross-chain UNION ALL tables via config-driven `build_evm_union_all_sql` macro.

**Files to Modify**:
- `nextgen_dbt/dbt_project.yml` - Add chain to `evm_chains` variable

**Implementation Steps**:

1. **Add chain to `evm_chains` config in `dbt_project.yml`**:
   ```yaml
   vars:
     evm_chains:
       - name: ethereum
         model_ref: gold_ethereum
         fact_types: [blocks, events, transactions, traces]
       - name: kaia
         model_ref: gold_kaia
         fact_types: [blocks, events, transactions, traces]
       - name: abstract
         model_ref: gold_abstract
         fact_types: [blocks, events, transactions, traces]
       # Add new chain:
       - name: {chain}
         model_ref: gold_{chain}
         fact_types: [blocks, events, transactions, traces]  # Adjust if traces not available
   ```

2. **The `build_evm_union_all_sql` macro handles everything automatically**:
   - Reads `evm_chains` from config
   - Generates UNION ALL for each chain
   - Detects new chains (not in target table) → full load
   - Existing chains → incremental with `build_chain_date_cte_filter`
   - Uses `chain` column for filtering (no `artemis_chain_id` mapping needed)

3. **No manual UNION ALL code changes needed**:
   - The unified models (`fact_evm_*`) use `{{ build_evm_union_all_sql('transactions') }}`
   - Just add your chain to the config and rebuild

**CRITICAL - Schema Compatibility Test** (must succeed!):
```sql
-- Test UNION ALL works (no data, just schema check)
SELECT * FROM GOLD.ETHEREUM.fact_transactions
UNION ALL
SELECT * FROM GOLD.{CHAIN}.fact_transactions
LIMIT 0;
```

**If this fails**: Schema mismatch! Go back to Silver layer and fix alignment.

**Validation**:
```bash
# Build unified tables with new chain
dbt run --select chains.evm.all.fact_evm_transactions --vars '{"test_mode": true}'
dbt run --select chains.evm.all.fact_evm_events --vars '{"test_mode": true}'
dbt run --select chains.evm.all.fact_evm_traces --vars '{"test_mode": true}'
dbt run --select chains.evm.all.fact_evm_blocks --vars '{"test_mode": true}'
```

**Success Criteria**:
- [ ] All unified tables build successfully
- [ ] UNION ALL test query succeeds
- [ ] Row counts include new chain data
- [ ] No schema errors

---

## Final Validation

### End-to-End Test

**Full pipeline build**:
```bash
# Build entire chain (all layers)
dbt run --select +chains.evm.{chain}.* --vars '{"test_mode": true}'

# Build unified layer
dbt run --select +core.evm.* --vars '{"test_mode": true}'

# Verify CORE layer auto-processes chain
dbt run --select fact_evm_native_transfers --vars '{"test_mode": true}'
dbt run --select agg_evm_address_balances --vars '{"test_mode": true}'
```

### Row Count Validation

**Compare with legacy** (if applicable):
```sql
SELECT 'legacy' as source, COUNT(*) as tx_count
FROM dbt.staging.fact_{chain}_transactions
WHERE block_timestamp >= CURRENT_DATE - 30

UNION ALL

SELECT 'nextgen' as source, COUNT(*) as tx_count
FROM GOLD.{CHAIN}.fact_transactions
WHERE block_date >= CURRENT_DATE - 30;

-- Expectation: Within 1% match
```

### Spot-Check Metrics

**Verify correctness**:
```sql
-- Transaction volume by day
SELECT
    block_date,
    COUNT(*) as tx_count,
    SUM(value) as total_value_transferred,
    AVG(tx_fee) as avg_tx_fee
FROM GOLD.{CHAIN}.fact_transactions
WHERE block_date >= CURRENT_DATE - 7
GROUP BY block_date
ORDER BY block_date;

-- Native transfers in CORE
SELECT COUNT(*) as native_transfer_count
FROM chains.evm.all.fact_evm_native_transfers
WHERE chain = '{chain}'
    AND block_date >= CURRENT_DATE - 7;

-- Address balances computed
SELECT COUNT(DISTINCT address) as unique_addresses
FROM chains.evm.all.agg_evm_address_balances
WHERE chain = '{chain}';
```

### Success Checklist

**All criteria MUST pass**:
- [ ] All layers build successfully (RAW → BRONZE → SILVER → GOLD)
- [ ] Chain added to all unified tables (transactions, events, traces)
- [ ] Schema validation passes (UNION ALL test succeeds)
- [ ] Row counts within 1% of legacy (if applicable)
- [ ] CORE layer automatically processes chain (native transfers, balances appear)
- [ ] Test mode builds complete in < 30 minutes
- [ ] No type mismatches or schema errors
- [ ] Spot-check metrics look reasonable

---

## Common Pitfalls to Avoid

**CRITICAL - Layer Violations** (Will cause build failures):

### RAW Layer Violations
- ❌ Renaming columns (keep source names AS-IS)
- ❌ Using `LOWER()` on addresses (belongs in BRONZE)
- ❌ Computing `block_date` from timestamp (belongs in BRONZE)
- ❌ Splitting topics string to array (belongs in BRONZE)
- ❌ ANY transformations beyond type casting

### BRONZE Layer Violations
- ❌ Joining to transactions or other data tables (except gold_chains_metadata)
- ❌ Skipping address normalization (ALL addresses must be `LOWER()`)
- ❌ Skipping row hashing (source_row_hash required)
- ❌ Not injecting chain metadata (artemis_chain_id, vm_type required)

### SILVER Layer Violations
- ❌ Heavy transformations (those belong in BRONZE)
- ❌ Address normalization (already done in BRONZE)
- ❌ Forgetting to preserve bronze_source_row_hash when recomputing hash
- ❌ Not recomputing hash when enriching (e.g., adding tx_from_address)

### GOLD Layer Violations
- ❌ Heavy transformations (thin SELECT from Silver only)
- ❌ Complex calculations (already done in BRONZE)
- ❌ Joins (already done in SILVER)
- ❌ Skipping test mode filtering

### General Pitfalls

- ❌ **Don't skip legacy code review** - Chain-specific conditionals must be migrated to chain layers
- ❌ **Don't assume data format** - Extract sample data, validate assumptions
- ❌ **Don't forget schema alignment** - UNION ALL requires exact schema match
- ❌ **Don't include immutable fields in hash** - Only hash mutable columns (exclude block_number, transaction_hash, timestamps)
- ❌ **Don't forget test mode** - Add test_mode_filter to RAW and GOLD layers
- ❌ **Don't skip deduplication** - Providers may have duplicate records
- ❌ **Don't forget chain metadata** - Must join to gold_chains_metadata for artemis_chain_id
- ❌ **Don't skip incremental filtering** - Use date_based + hash_based filters
- ❌ **Don't forget lookback days** - RAW=5, BRONZE=3, SILVER=3, GOLD=3
- ❌ **Don't skip validation** - Compare row counts, test UNION, verify CORE processing

---

## Troubleshooting Common Issues

**UNION ALL fails with type mismatch**:
- Cause: Schema not aligned with Ethereum
- Fix: Run schema comparison query, fix data types in Silver layer

**Nonce field causing numeric errors**:
- Cause: Not converted from hex to number in Bronze
- Fix: Check provider pattern in migration guide, apply correct conversion

**Gas prices too high/low**:
- Cause: Wrong units (Gwei vs Wei)
- Fix: Flipside needs × 1e9, Dune/Goldsky already in Wei

**Addresses not lowercase**:
- Cause: Forgot LOWER() in Bronze
- Fix: Add `lower()` to all address fields in Bronze

**Row counts much lower than expected**:
- Cause: Test mode too restrictive or deduplication too aggressive
- Fix: Check test_mode_filter lookback_days, verify deduplication logic

**Hash-based incremental not working**:
- Cause: Hash includes immutable fields or metadata
- Fix: Exclude block_number, timestamps, ingested_at, updated_at from hash

---

## Template Variables

- `{CHAIN_NAME}`: Chain name (lowercase, e.g., "optimism")
- `{PROVIDER}`: Data provider (Flipside/Dune/Goldsky)
- `{chain_name}`: Same as CHAIN_NAME, for use in code
- `{chain}`: Same as CHAIN_NAME, for use in file names
- `{reference_chain}`: kaia (Dune), abstract (Goldsky), ethereum (Flipside)

---

**Document Version**: 2025-12-31
**Purpose**: Agent prompt for implementing chain migration
**Prerequisite**: Evaluation document must exist and chain must be in gold_chains_metadata

---

## Quick Reference Commands

```bash
# Test each layer individually
dbt run --select chains.evm.{chain}.raw.* --vars '{"test_mode": true}'
dbt run --select chains.evm.{chain}.bronze.* --vars '{"test_mode": true}'
dbt run --select chains.evm.{chain}.silver.* --vars '{"test_mode": true}'
dbt run --select chains.evm.{chain}.gold.* --vars '{"test_mode": true}'

# Build entire chain pipeline
dbt run --select +chains.evm.{chain}.* --vars '{"test_mode": true}'

# Full refresh (if needed)
dbt run --select +chains.evm.{chain}.* --full-refresh --vars '{"test_mode": true}'

# Build unified and CORE
dbt run --select +core.evm.* --vars '{"test_mode": true}'

# Test UNION ALL compatibility
# Run this SQL query directly:
# SELECT * FROM GOLD.ETHEREUM.fact_transactions
# UNION ALL
# SELECT * FROM GOLD.{CHAIN}.fact_transactions
# LIMIT 0;
```
