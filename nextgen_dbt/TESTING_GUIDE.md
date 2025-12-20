# Testing Guide: End-to-End Flow with Limited Data

## ❌ Don't Use LIMIT at RAW Layer

**Why not?**
- RAW layer is a **view** - LIMIT would break the view definition
- LIMIT is non-deterministic (unless you ORDER BY first)
- Breaks incremental logic (can't properly test incremental merges)
- Hard to remember to remove before production
- Doesn't test realistic data patterns

---

## ✅ Better Testing Strategies

### 1. **Use Date Filters via `--vars`** (RECOMMENDED) ✅ **IMPLEMENTED**

Test mode is now implemented in all RAW layer models! Simply use `--vars` to enable it:

**How it works:**
- All RAW models check for `test_mode` variable
- When `test_mode: true`, they filter by date range
- **Default**: Last 30 days (no date vars needed - uses `dateadd(day, -30, current_date)` to `current_date`)
- **Override**: Can provide custom dates via `--vars` to override defaults

**Run with test variables:**

```bash
# Test with default (last 30 days) - simplest!
dbt build --select raw_ethereum_event_logs+ \
  --vars '{"test_mode": true}'

# Test with custom date range (overrides default)
dbt build --select raw_ethereum_event_logs+ \
  --vars '{"test_mode": true, "test_start_date": "2024-01-01", "test_end_date": "2024-01-02"}'

# Test with last 7 days
dbt build --select chains.evm.ethereum.* \
  --vars '{"test_mode": true, "test_start_date": "2024-12-01", "test_end_date": "2024-12-08"}'
```

**Benefits:**
- ✅ Deterministic (specific date range)
- ✅ Tests realistic data patterns
- ✅ Easy to toggle on/off
- ✅ Can test incremental logic properly
- ✅ No code changes needed in production
- ✅ Always current (defaults to last 30 days)

**Special Case: Genesis Transactions**

Genesis transactions are all from a single historical date (2015-07-29), so date filtering is awkward. Instead, `raw_ethereum_genesis_transactions` uses `LIMIT` in test mode:

```bash
# Test with default limit (10000 rows)
dbt build --select raw_ethereum_genesis_transactions+ \
  --vars '{"test_mode": true}'

# Test with custom limit
dbt build --select raw_ethereum_genesis_transactions+ \
  --vars '{"test_mode": true, "test_limit": 1000}'
```

This ensures genesis transactions are always included in testing without awkward date range checks.

---

### 2. **Use dbt `--select` with Upstream Dependencies**

Test specific models and their dependencies:

```bash
# Test just events flow
dbt build --select raw_ethereum_event_logs+ bronze_ethereum_events+ silver_ethereum_events+ gold_ethereum_events

# Test entire Ethereum chain
dbt build --select chains.evm.ethereum.*

# Test processed layer only (assumes upstream exists)
dbt build --select processed.evm.*

# Test specific model and all downstream
dbt build --select bronze_ethereum_events+
```

**Benefits:**
- ✅ No code changes needed
- ✅ Fast iteration on specific models
- ✅ Can test individual layers independently

---

### 3. **Use `--full-refresh` for Clean Testing**

When testing incrementals, use `--full-refresh` to start fresh:

```bash
# Full refresh a specific model chain
dbt build --select raw_ethereum_event_logs+ bronze_ethereum_events+ \
  --full-refresh \
  --vars '{"test_mode": true, "test_start_date": "2024-01-01", "test_end_date": "2024-01-02"}'
```

**Benefits:**
- ✅ Clean slate for testing
- ✅ Tests full refresh behavior
- ✅ Easier to debug issues

---

### 4. **Create Test Profiles/Environments**

Use different dbt profiles for testing:

**`profiles.yml` (test profile):**
```yaml
test:
  outputs:
    test:
      type: snowflake
      database: TEST_DB  # Separate test database
      schema: TEST_SCHEMA
      # ... other config
  target: test
```

**Benefits:**
- ✅ Isolated test environment
- ✅ No risk to production data
- ✅ Can test with full data in test DB

---

### 5. **Use dbt `--defer` for Incremental Testing**

Test incrementals by deferring to existing production tables:

```bash
# Build new models, but reference existing production tables for upstream
dbt build --select processed.evm.fact_transfers \
  --defer \
  --state ./target
```

**Benefits:**
- ✅ Tests incremental logic against real data
- ✅ Faster than building entire chain
- ✅ Validates schema compatibility

---

## Recommended Testing Workflow

### For Initial Development:

```bash
# 0. Build chains dimension first (required for bronze layer)
dbt seed --select chains_seed
dbt run --select +dim_chains

# 1. Test RAW → BRONZE with default (last 30 days)
dbt build --select raw_ethereum_events+ bronze_ethereum_events \
  --vars '{"test_mode": true}'

# 2. Test BRONZE → SILVER
dbt build --select bronze_ethereum_events+ silver_ethereum_events \
  --vars '{"test_mode": true}'

# 3. Test SILVER → GOLD
dbt build --select silver_ethereum_events+ gold_ethereum_events \
  --vars '{"test_mode": true}'

# 4. Test OUTPUTS layer
dbt build --select gold_ethereum_events+ fact_evm_decoded_events+ fact_evm_token_transfers \
  --vars '{"test_mode": true}'

# 5. Test end-to-end (last 30 days)
dbt build --select raw_ethereum_events+ \
  --vars '{"test_mode": true}'

# Or test with custom date range (1 day)
dbt build --select raw_ethereum_events+ \
  --vars '{"test_mode": true, "test_start_date": "2024-12-01", "test_end_date": "2024-12-02"}'
```

### For Validation:

```bash
# Build chains dimension first
dbt seed --select chains_seed
dbt run --select +dim_chains

# Test with default (last 30 days)
dbt build --select chains.evm.ethereum.* \
  --vars '{"test_mode": true}'

# Test with custom date range (7 days)
dbt build --select chains.evm.ethereum.* \
  --vars '{"test_mode": true, "test_start_date": "2024-12-01", "test_end_date": "2024-12-08"}'

# Test outputs layer (last 30 days)
dbt build --select outputs.chain_derived.evm.* \
  --vars '{"test_mode": true}'

# Test full pipeline (chains + outputs)
dbt build --select chains.evm.ethereum.* outputs.chain_derived.evm.* \
  --vars '{"test_mode": true}'
```

---

## Implementation: Test Mode Support ✅ **COMPLETE**

Test mode has been implemented in:
- ✅ `test_mode_filter` macro - Centralized test mode filtering logic
- ✅ `date_based_incremental_filter` macro - Standardized date-based filtering
- ✅ All RAW layer models - Use macros for filtering
  - `raw_ethereum_events.sql`
  - `raw_ethereum_transactions.sql`
  - `raw_ethereum_traces.sql`
  - `raw_ethereum_blocks.sql`
  - `raw_ethereum_genesis_transactions.sql` (uses LIMIT in test mode)
- ✅ All GOLD layer models - Use `test_mode_filter` macro

**Default configuration in `dbt_project.yml`:**
```yaml
vars:
  test_mode: false  # Set to true for testing
  test_start_date: null  # null = use relative date (30 days ago)
  test_end_date: null    # null = use relative date (today)
```

**Key Features:**
- ✅ **Default behavior**: Last 30 days (no date vars needed)
- ✅ **Override support**: Can still provide custom dates via `--vars`
- ✅ **Always current**: Relative dates ensure you're always testing recent data
- ✅ **Centralized logic**: All filtering via reusable macros
- ✅ **Separation of concerns**: Timestamp filter (performance) + test mode filter (testing)

---

## Quick Reference

| Scenario | Command |
|----------|---------|
| Build chains dimension | `dbt seed --select chains_seed && dbt run --select +dim_chains` |
| Test RAW layer only (last 30 days) | `dbt build --select raw_ethereum_events --vars '{"test_mode": true}'` |
| Test full chain (last 30 days) | `dbt build --select chains.evm.ethereum.* --vars '{"test_mode": true}'` |
| Test outputs layer | `dbt build --select outputs.chain_derived.evm.* --vars '{"test_mode": true}'` |
| Full refresh test (last 30 days) | `dbt build --select raw_ethereum_events+ --full-refresh --vars '{"test_mode": true}'` |
| Test with custom date range | `dbt build --select raw_ethereum_events+ --vars '{"test_mode": true, "test_start_date": "2024-12-01", "test_end_date": "2024-12-08"}'` |
| Test with 1 day of data | `dbt build --select raw_ethereum_events+ --vars '{"test_mode": true, "test_start_date": "2024-12-01", "test_end_date": "2024-12-02"}'` |

---

## Summary

**✅ DO:**
- Build chains dimension first (`dbt seed --select chains_seed && dbt run --select +dim_chains`)
- Use `--vars` with date filters
- Use `--select` to test specific models
- Use `--full-refresh` for clean testing
- Test incrementally (one layer at a time)
- Verify `artemis_chain_id` and `vm_type` are present in all models

**❌ DON'T:**
- Add LIMIT to RAW layer models (except genesis transactions)
- Hardcode test filters in production code
- Test with non-deterministic data
- Skip testing incremental logic
- Forget to build `dim_chains` before building bronze layer

