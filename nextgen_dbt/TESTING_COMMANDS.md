# Testing Commands: Practical Test Mode Usage

## How Test Mode Works with Views

**Key Point:** RAW models are **views**, so test mode filtering happens at query time, not at view creation time.

When you run:
```bash
dbt build --select bronze_ethereum_events --vars '{"test_mode": true}'
```

Here's what happens:
1. ✅ dbt compiles `raw_ethereum_event_logs` view **with** the test_mode WHERE clause
2. ✅ dbt builds `bronze_ethereum_events` table
3. ✅ Bronze queries the RAW view, which **automatically filters** to last 30 days
4. ✅ Bronze processes only the filtered data

**Result:** You get a Bronze table with only test data, even though you only targeted Bronze!

---

## Progressive Testing Strategy

### Phase 1: Test Individual RAW Views (Verify Test Mode Works)

```bash
# Test that RAW views compile correctly with test mode
dbt compile --select raw_ethereum_* \
  --vars '{"test_mode": true}'

# Verify the compiled SQL has the WHERE clause
# Check: target/compiled/nextgen_dbt/models/chains/evm/ethereum/raw/raw_ethereum_blocks.sql
```

### Phase 2: Test RAW → BRONZE (Single Model)

```bash
# Test one bronze model end-to-end (default: last 30 days)
dbt build --select bronze_ethereum_blocks \
  --vars '{"test_mode": true}'

# Verify row count
dbt run-operation query --args '{sql: "SELECT COUNT(*) FROM BRONZE.ETHEREUM.BRONZE_ETHEREUM_BLOCKS"}'

# Test with custom date range (1 day)
dbt build --select bronze_ethereum_blocks \
  --vars '{"test_mode": true, "test_start_date": "2024-12-01", "test_end_date": "2024-12-02"}'

# Test genesis transactions (uses LIMIT)
dbt build --select bronze_ethereum_genesis_transactions \
  --vars '{"test_mode": true}'

# Test with smaller limit for genesis
dbt build --select bronze_ethereum_genesis_transactions \
  --vars '{"test_mode": true, "test_limit": 1000}'
```

### Phase 3: Test RAW → BRONZE (All Core Tables)

```bash
# Test all bronze models with default (last 30 days)
dbt build --select chains.evm.ethereum.bronze.* \
  --vars '{"test_mode": true}'

# This will build:
# - bronze_ethereum_blocks
# - bronze_ethereum_events
# - bronze_ethereum_transactions
# - bronze_ethereum_traces
# - bronze_ethereum_genesis_transactions
# All using filtered RAW views automatically!
```

### Phase 4: Test BRONZE → SILVER

```bash
# Test one silver model (will build bronze dependencies automatically)
dbt build --select silver_ethereum_blocks \
  --vars '{"test_mode": true}'

# Test all silver models
dbt build --select chains.evm.ethereum.silver.* \
  --vars '{"test_mode": true}'

# This builds:
# - All bronze dependencies (with test mode filtering)
# - All silver models (processing filtered bronze data)
```

### Phase 5: Test Chains Dimension Table

```bash
# Build chains dimension table (required for bronze layer)
dbt seed --select chains_seed

# Build chains dimension (raw → bronze → silver → gold)
dbt build --select +dim_chains \
  --vars '{"test_mode": true}'

# Verify chains dimension
dbt run-operation query --args '{sql: "SELECT * FROM GOLD.CHAINS_METADATA.DIM_CHAINS WHERE is_current = true"}'
```

### Phase 6: Test Full Chain (RAW → GOLD)

```bash
# IMPORTANT: Build chains dimension first (bronze layer depends on it)
dbt seed --select chains_seed
dbt run --select +dim_chains

# Test entire Ethereum chain end-to-end
dbt build --select chains.evm.ethereum.* \
  --vars '{"test_mode": true}'

# This builds:
# - RAW tables (with test mode filtering via test_mode_filter macro)
# - BRONZE tables (from filtered RAW, sources artemis_chain_id from dim_chains)
# - SILVER tables (from filtered BRONZE)
# - GOLD tables (from filtered SILVER)
```

### Phase 7: Test Outputs Layer

```bash
# Build outputs layer (requires gold layer to be built first)
dbt build --select outputs.chain_derived.evm.* \
  --vars '{"test_mode": true}'

# This builds:
# - fact_evm_decoded_events
# - fact_evm_token_transfers
# - fact_evm_native_transfers
# - fact_evm_transfers
# - fact_evm_address_credits
# - fact_evm_address_debits
# - agg_evm_address_balances

# Test specific output model
dbt build --select fact_evm_transfers \
  --vars '{"test_mode": true}'
```

### Phase 8: Test with Full Refresh (Clean Slate)

```bash
# Full refresh bronze (useful for testing incremental logic)
dbt build --select bronze_ethereum_blocks \
  --full-refresh \
  --vars '{"test_mode": true}'

# Full refresh entire chain
dbt build --select chains.evm.ethereum.* \
  --full-refresh \
  --vars '{"test_mode": true}'
```

---

## Validation Queries

After building, verify the data:

```sql
-- Check date ranges in bronze
SELECT 
    MIN(block_timestamp) as min_date,
    MAX(block_timestamp) as max_date,
    COUNT(*) as row_count
FROM BRONZE.ETHEREUM.BRONZE_ETHEREUM_BLOCKS;

-- Should show last 30 days (or your custom range)

-- Check row counts across layers
SELECT 
    'bronze_blocks' as table_name,
    COUNT(*) as rows
FROM BRONZE.ETHEREUM.BRONZE_ETHEREUM_BLOCKS
UNION ALL
SELECT 
    'silver_blocks',
    COUNT(*)
FROM SILVER.ETHEREUM.SILVER_ETHEREUM_BLOCKS
UNION ALL
SELECT 
    'gold_blocks',
    COUNT(*)
FROM GOLD.ETHEREUM.GOLD_ETHEREUM_BLOCKS;

-- Verify address normalization (should all be lowercase)
SELECT 
    COUNT(*) as total,
    COUNT(CASE WHEN miner = LOWER(miner) THEN 1 END) as normalized
FROM BRONZE.ETHEREUM.BRONZE_ETHEREUM_BLOCKS;

-- normalized should equal total

-- Verify row hashes exist (column name: source_row_hash)
SELECT 
    COUNT(*) as total,
    COUNT(source_row_hash) as has_hashes
FROM BRONZE.ETHEREUM.BRONZE_ETHEREUM_BLOCKS;

-- has_hashes should equal total

-- Verify artemis_chain_id and vm_type are present
SELECT 
    COUNT(*) as total,
    COUNT(DISTINCT artemis_chain_id) as unique_chain_ids,
    COUNT(DISTINCT vm_type) as unique_vm_types
FROM BRONZE.ETHEREUM.BRONZE_ETHEREUM_BLOCKS;

-- Should have 1 unique chain_id and 1 vm_type for Ethereum
```

---

## Recommended Testing Workflow

### 1. **Start Small (Single Model)**
```bash
# Test one model first
dbt build --select bronze_ethereum_blocks \
  --vars '{"test_mode": true}'

# Verify it worked
dbt run-operation query --args '{sql: "SELECT COUNT(*) FROM BRONZE.ETHEREUM.BRONZE_ETHEREUM_BLOCKS"}'
```

### 2. **Test All Bronze**
```bash
# Build all bronze models
dbt build --select chains.evm.ethereum.bronze.* \
  --vars '{"test_mode": true}'

# Run tests
dbt test --select chains.evm.ethereum.bronze.*
```

### 3. **Build Chains Dimension (Required First)**
```bash
# Build chains dimension (required for bronze layer)
dbt seed --select chains_seed
dbt run --select +dim_chains
```

### 4. **Test Full Chain**
```bash
# Build entire chain (assumes dim_chains is built)
dbt build --select chains.evm.ethereum.* \
  --vars '{"test_mode": true}'

# Run all tests
dbt test --select chains.evm.ethereum.*
```

### 5. **Test Outputs Layer**
```bash
# Build outputs layer
dbt build --select outputs.chain_derived.evm.* \
  --vars '{"test_mode": true}'

# Run outputs tests
dbt test --select outputs.chain_derived.evm.*
```

### 6. **Test Incremental Logic**
```bash
# First run
dbt build --select bronze_ethereum_blocks \
  --vars '{"test_mode": true, "test_start_date": "2024-12-01", "test_end_date": "2024-12-02"}'

# Second run (should only process new data)
dbt build --select bronze_ethereum_blocks \
  --vars '{"test_mode": true, "test_start_date": "2024-12-01", "test_end_date": "2024-12-03"}'

# Verify incremental worked (should only add 1 day of data)
```

---

## Troubleshooting

### Issue: Bronze table has more rows than expected

**Check:** Did you forget to pass `test_mode`?
```bash
# Wrong - no test mode
dbt build --select bronze_ethereum_blocks

# Correct - with test mode
dbt build --select bronze_ethereum_blocks --vars '{"test_mode": true}'
```

### Issue: Genesis transactions not included

**Check:** Genesis uses LIMIT, not date filtering
```bash
# Make sure test_mode is enabled
dbt build --select bronze_ethereum_genesis_transactions \
  --vars '{"test_mode": true}'
```

### Issue: View compilation errors

**Check:** Verify RAW views compile correctly
```bash
dbt compile --select raw_ethereum_* \
  --vars '{"test_mode": true}'

# Check compiled SQL in target/compiled/
```

---

## Quick Reference

| Command | What It Does |
|---------|-------------|
| `dbt seed --select chains_seed` | Load chains seed file (required first) |
| `dbt run --select +dim_chains` | Build chains dimension table |
| `dbt build --select bronze_ethereum_blocks --vars '{"test_mode": true}'` | Build one bronze model with test data |
| `dbt build --select chains.evm.ethereum.bronze.* --vars '{"test_mode": true}'` | Build all bronze models |
| `dbt build --select chains.evm.ethereum.* --vars '{"test_mode": true}'` | Build entire chain |
| `dbt build --select outputs.chain_derived.evm.* --vars '{"test_mode": true}'` | Build all outputs models |
| `dbt test --select chains.evm.ethereum.*` | Run all chain tests |
| `dbt test --select outputs.chain_derived.evm.*` | Run all outputs tests |
| `dbt compile --select raw_ethereum_* --vars '{"test_mode": true}'` | Verify RAW models compile |

---

## Pro Tips

1. **Build chains dimension first**: Bronze layer requires `dim_chains` to be built first
2. **Always use `--vars`**: Test mode only works when explicitly enabled
3. **Check compiled SQL**: Use `dbt compile` to verify WHERE clauses are added
4. **Start small**: Test one model before testing the full chain
5. **Verify row counts**: Use validation queries to ensure test mode worked
6. **Test incrementals**: Run twice with different date ranges to test incremental logic
7. **Verify new columns**: Check that `artemis_chain_id` and `vm_type` are present in all models

