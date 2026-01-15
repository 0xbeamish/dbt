# Chain-Aware Incrementals: Troubleshooting Guide

Common issues and solutions.

---

## Issue: New Chain Treated as Incremental (Should Be Full Load)

**Symptoms**:
- Added new chain to `dbt_project.yml`
- Expected full load (`where 1=1`)
- Seeing incremental predicate (`where block_date >= ...`)

**Diagnosis**:
```bash
# Check compiled SQL
dbt compile --select fact_evm_blocks
cat target/compiled/artemis_nextgen/models/chains/evm/all/fact_evm_blocks.sql | grep -A 2 "NEW CHAIN"
```

**Possible Causes**:

### Cause 1: Chain Already in Registry
```sql
-- Check registry
SELECT * FROM CORE.EVM.fact_evm_chain_registry
WHERE fact_type = 'blocks'
  AND artemis_chain_id = 'base_chain_id';
```

If chain exists with `record_count > 0`, it's not "new" anymore.

**Solution**: If you need to force reload:
```bash
dbt run --select fact_evm_blocks --vars '{"force_full_chains": ["base"]}'
```

### Cause 2: Registry Doesn't Exist (Cold Start)
```sql
-- Check if registry exists
SELECT COUNT(*) FROM CORE.EVM.fact_evm_chain_registry;
```

If registry doesn't exist, all chains fall back to incremental (safe default).

**Solution**: Create registry first:
```bash
dbt run --select int_evm_fact_chain_registry
dbt run --selector evm_blocks_with_registry
```

### Cause 3: Chain ID Mapping Missing
```bash
# Check macro
cat macros/helpers/get_artemis_chain_id_map.sql | grep "base"
```

If chain not in mapping, macro will error.

**Solution**: Add to `get_artemis_chain_id_map.sql`:
```sql
{% macro get_artemis_chain_id_map() %}
    {{ return({
        'ethereum': 'f38cb808e213b4972ff42b8af9a04bf6',
        'kaia': 'd9545e96092966f6949d02c0f0bddc3b',
        'abstract': '4e7e8dc2e39f42419f35f5b3f4d9df09',
        'base': 'YOUR_BASE_CHAIN_ID_HERE'
    }) }}
{% endmacro %}
```

---

## Issue: Forced Chain Creating Duplicates

**Symptoms**:
- Forced full reload for existing chain
- Seeing duplicate records in target table
- `COUNT(*)` higher than expected

**Diagnosis**:
```sql
-- Check for duplicates
SELECT
    block_number,
    artemis_chain_id,
    COUNT(*) as duplicate_count
FROM GOLD.EVM.fact_blocks
WHERE artemis_chain_id = 'ethereum_id'
GROUP BY 1, 2
HAVING COUNT(*) > 1
LIMIT 10;
```

**Possible Causes**:

### Cause 1: Missing OR Clause in Predicate

Check compiled SQL:
```bash
dbt compile --select fact_evm_blocks --vars '{"force_full_chains": ["ethereum"]}'
cat target/compiled/artemis_nextgen/models/chains/evm/all/fact_evm_blocks.sql | grep "incremental_predicates"
```

Expected to see:
```sql
dbt_internal_dest.block_date >= dateadd(day, -4, sysdate())
OR dbt_internal_dest.artemis_chain_id IN ('ethereum_id')
```

If OR clause missing, target predicate not working correctly.

**Solution**: Check `build_chain_date_pred_filter` macro:
```bash
cat macros/incremental/build_chain_date_pred_filter.sql
```

### Cause 2: Wrong Unique Key
```sql
-- Check model config
unique_key=["block_number", "artemis_chain_id"]
```

If unique key doesn't include `artemis_chain_id`, MERGE won't dedupe per chain.

**Solution**: Update model config to include both columns.

### Cause 3: Ran Without force_full_chains Var

If you compiled with forced chain but ran without it:
```bash
# Compiled with forced chain
dbt compile --vars '{"force_full_chains": ["ethereum"]}'

# But ran without it (WRONG)
dbt run --select fact_evm_blocks
```

Source CTE will have `where 1=1`, but target predicate won't have OR clause.

**Solution**: Always pass vars consistently:
```bash
dbt run --select fact_evm_blocks --vars '{"force_full_chains": ["ethereum"]}'
```

**Recovery**: Fix duplicates:
```sql
-- Create clean version
CREATE OR REPLACE TABLE GOLD.EVM.fact_blocks_clean AS
SELECT * FROM (
    SELECT *,
           ROW_NUMBER() OVER (
               PARTITION BY block_number, artemis_chain_id
               ORDER BY updated_at DESC
           ) as rn
    FROM GOLD.EVM.fact_blocks
)
WHERE rn = 1;

-- Swap tables
ALTER TABLE GOLD.EVM.fact_blocks RENAME TO fact_blocks_backup;
ALTER TABLE GOLD.EVM.fact_blocks_clean RENAME TO fact_blocks;
```

---

## Issue: Registry Not Updating

**Symptoms**:
- Fact table runs successfully
- Registry shows old counts
- `last_processed_at` not updating

**Diagnosis**:
```sql
-- Check registry staleness
SELECT
    fact_type,
    artemis_chain_id,
    record_count,
    last_processed_at,
    DATEDIFF(hour, last_processed_at, CURRENT_TIMESTAMP) as hours_stale
FROM CORE.EVM.fact_evm_chain_registry
WHERE fact_type = 'blocks'
ORDER BY hours_stale DESC;
```

**Possible Causes**:

### Cause 1: Registry Not Running After Fact Table
```bash
# Are you using selectors?
dbt list --selector evm_blocks_with_registry

# Should show both:
# - fact_evm_blocks
# - int_evm_fact_chain_registry
```

If not using selectors, registry not running.

**Solution**: Use selectors:
```bash
dbt run --selector evm_blocks_with_registry
```

### Cause 2: Registry Query Timing Out
```sql
-- Check registry model
-- Is it querying massive fact tables without filters?
WHERE ingested_at > (
    SELECT COALESCE(MAX(last_processed_at), '1900-01-01')
    FROM {{ this }}
)
```

If `last_processed_at` is very old, query might be huge.

**Solution**: Update registry with recent timestamp:
```sql
UPDATE CORE.EVM.fact_evm_chain_registry
SET last_processed_at = CURRENT_TIMESTAMP - INTERVAL '7 days'
WHERE fact_type = 'blocks';
```

Then run registry:
```bash
dbt run --select int_evm_fact_chain_registry
```

### Cause 3: Registry Protected from Full Refresh
```yaml
# Registry config
tags=["protect_from_full_refresh"]
full_refresh=var("allow_full_refresh_protected", false)
```

If you ran `--full-refresh`, registry won't rebuild.

**Solution**: If you really need full refresh:
```bash
dbt run --select int_evm_fact_chain_registry --full-refresh \
    --vars '{"allow_full_refresh_protected": true}'
```

---

## Issue: Performance Degradation

**Symptoms**:
- Fact table runs taking longer
- Snowflake credits increasing
- Query profiles show full table scans

**Diagnosis**:
```sql
-- Check query history
SELECT
    query_text,
    execution_time / 1000 as execution_seconds,
    bytes_scanned,
    rows_produced
FROM SNOWFLAKE.ACCOUNT_USAGE.QUERY_HISTORY
WHERE query_text ILIKE '%fact_evm_blocks%'
  AND start_time >= DATEADD(day, -7, CURRENT_TIMESTAMP)
ORDER BY start_time DESC
LIMIT 10;
```

**Possible Causes**:

### Cause 1: Clustering Degraded
```sql
-- Check clustering health
SELECT SYSTEM$CLUSTERING_INFORMATION('GOLD.EVM.fact_blocks');
```

If average overlap > 50%, clustering degraded.

**Solution**: Reclustering:
```sql
ALTER TABLE GOLD.EVM.fact_blocks RESUME RECLUSTER;
```

### Cause 2: Too Many Forced Chains
```bash
# Are you forcing multiple chains?
dbt run --vars '{"force_full_chains": ["ethereum", "kaia", "abstract"]}'
```

This essentially becomes a full refresh.

**Solution**: Force chains individually:
```bash
dbt run --selector evm_blocks_with_registry --vars '{"force_full_chains": ["ethereum"]}'
# Wait for completion, then:
dbt run --selector evm_blocks_with_registry --vars '{"force_full_chains": ["kaia"]}'
```

### Cause 3: Lookback Too Large
```yaml
# dbt_project.yml
vars:
  lookback_days: 30  # Too large!
```

Larger lookback = more data scanned.

**Solution**: Optimize lookback:
```yaml
vars:
  lookback_days: 3  # Recommended: 3-7 days
```

### Cause 4: Missing Incremental Predicates
```bash
# Check compiled SQL
dbt compile --select fact_evm_blocks
cat target/compiled/artemis_nextgen/models/chains/evm/all/fact_evm_blocks.sql | grep -i "WHERE dbt_internal_dest"
```

If no predicates in MERGE, scanning entire target.

**Solution**: Check model config:
```sql
{{ config(
    incremental_predicates=[
        build_chain_date_pred_filter(lookback_days, force_full_chains)
    ]
) }}
```

---

## Issue: Selector Not Found

**Symptoms**:
```
Error: Selector 'evm_blocks_with_registry' not found
```

**Diagnosis**:
```bash
# Check if selectors.yml exists
ls -la selectors.yml

# List available selectors
dbt list --selectors
```

**Solution**:

### Option 1: Create selectors.yml
```bash
# File should be at project root
touch selectors.yml
```

See `selectors.yml` template in repo.

### Option 2: Use Manual Orchestration
```bash
# Run manually
dbt run --select fact_evm_blocks int_evm_fact_chain_registry
```

---

## Issue: Compilation Error - 'this' is undefined

**Symptoms**:
```
Compilation Error: 'this' is undefined
in macro build_evm_union_all_sql
```

**Diagnosis**:
This happens when calling macros that use `is_incremental()` from operations.

**Solution**:

### Don't call build_evm_union_all_sql() from operations
```bash
# WRONG - macro needs model context
dbt run-operation test_fact_predicates

# RIGHT - compile actual model
dbt compile --select fact_evm_blocks
```

The test operation should show conceptual SQL, not call `build_evm_union_all_sql()` directly.

---

## Issue: New Chain Not in Chain ID Map

**Symptoms**:
```
Compilation Error: Chain 'base' not found in chain_id_map
```

**Solution**:

Add to `macros/helpers/get_artemis_chain_id_map.sql`:
```sql
{% macro get_artemis_chain_id_map() %}
    {{ return({
        'ethereum': 'f38cb808e213b4972ff42b8af9a04bf6',
        'kaia': 'd9545e96092966f6949d02c0f0bddc3b',
        'abstract': '4e7e8dc2e39f42419f35f5b3f4d9df09',
        'base': 'NEW_CHAIN_ID_HERE'  -- Add this
    }) }}
{% endmacro %}
```

**How to get chain ID**:
```sql
-- From chains metadata table
SELECT artemis_chain_id, chain_name
FROM GOLD.CHAINS_METADATA.chains
WHERE chain_name = 'base';
```

---

## Useful Diagnostic Queries

### Check Registry Health
```sql
SELECT
    fact_type,
    COUNT(*) as chain_count,
    SUM(record_count) as total_records,
    MAX(last_processed_at) as most_recent_update,
    MIN(last_processed_at) as oldest_update,
    DATEDIFF(hour, MIN(last_processed_at), MAX(last_processed_at)) as update_spread_hours
FROM CORE.EVM.fact_evm_chain_registry
GROUP BY fact_type;
```

### Check Fact Table Distribution
```sql
SELECT
    artemis_chain_id,
    COUNT(*) as record_count,
    MIN(block_date) as earliest_block,
    MAX(block_date) as latest_block,
    MAX(ingested_at) as last_ingested
FROM GOLD.EVM.fact_blocks
GROUP BY artemis_chain_id
ORDER BY record_count DESC;
```

### Compare Registry vs Actual
```sql
-- What registry thinks
SELECT
    artemis_chain_id,
    record_count as registry_count
FROM CORE.EVM.fact_evm_chain_registry
WHERE fact_type = 'blocks'

UNION ALL

-- What fact table actually has
SELECT
    artemis_chain_id,
    COUNT(*) as actual_count
FROM GOLD.EVM.fact_blocks
GROUP BY artemis_chain_id;
```

### Check for Recent Changes
```sql
SELECT
    artemis_chain_id,
    COUNT(*) as records,
    MIN(block_date) as earliest,
    MAX(block_date) as latest
FROM GOLD.EVM.fact_blocks
WHERE ingested_at >= DATEADD(hour, -24, CURRENT_TIMESTAMP)
GROUP BY artemis_chain_id
ORDER BY records DESC;
```

---

**Related**: See [README.md](./README.md) for architecture details.
