# Performance Tuning Guide

## Overview

This guide provides strategies and tools for analyzing, monitoring, and optimizing the NextGen DBT pipeline for cost and runtime performance. After your initial runs complete, use these techniques to identify bottlenecks and optimize expensive operations.

---

## Quick Start: Post-Run Analysis

### Step 1: Get dbt Run Statistics

After a run completes, dbt generates execution metadata:

```bash
# View recent run summary
dbt run --select core.evm.* --vars '{"test_mode": true}'

# At the end, dbt shows:
# Completed successfully
# Done. PASS=X WARN=Y ERROR=Z SKIP=A TOTAL=B in XXs
```

**Look for**:
- Models taking >5 minutes (likely bottlenecks)
- Models using >1GB memory
- Failures or warnings

### Step 2: Check Snowflake Query History

```sql
-- View recent queries from dbt runs (last 24 hours)
select
    query_id,
    query_text,
    database_name,
    schema_name,
    execution_status,
    total_elapsed_time / 1000 as elapsed_seconds,
    bytes_scanned / pow(1024, 3) as gb_scanned,
    credits_used_cloud_services,
    warehouse_name,
    start_time
from snowflake.account_usage.query_history
where user_name = current_user()
    and start_time >= dateadd(hour, -24, current_timestamp)
    and query_text ilike '%dbt%'
order by total_elapsed_time desc
limit 50;
```

**Look for**:
- Queries with high `elapsed_seconds` (>300s)
- Queries with high `gb_scanned` (>100GB)
- Queries with high `credits_used_cloud_services`

### Step 3: Identify Expensive Models

```sql
-- Find most expensive models by runtime
select
    regexp_substr(query_text, 'ref\\("([^"]+)"\\)', 1, 1, 'e', 1) as model_name,
    count(*) as query_count,
    sum(total_elapsed_time) / 1000 as total_seconds,
    avg(total_elapsed_time) / 1000 as avg_seconds,
    max(total_elapsed_time) / 1000 as max_seconds,
    sum(bytes_scanned) / pow(1024, 3) as total_gb_scanned,
    sum(credits_used_cloud_services) as total_credits
from snowflake.account_usage.query_history
where user_name = current_user()
    and start_time >= dateadd(hour, -24, current_timestamp)
    and query_text ilike '%dbt%'
    and execution_status = 'SUCCESS'
group by model_name
order by total_seconds desc
limit 20;
```

---

## Monitoring Strategy

### 1. Runtime Monitoring

#### A. dbt Artifacts Analysis

After each run, dbt creates artifacts in `target/`:

```bash
# View run_results.json
cat target/run_results.json | jq '.results[] | {name: .unique_id, status: .status, execution_time: .execution_time}'

# Find slowest models
cat target/run_results.json | jq '.results | sort_by(.execution_time) | reverse | .[:10] | .[] | {model: .unique_id, seconds: .execution_time}'
```

**Key Metrics**:
- `execution_time` - Seconds to run model
- `adapter_response.rows_affected` - Rows inserted/updated
- `adapter_response.bytes_processed` - Data scanned

#### B. dbt Cloud Monitoring (if using dbt Cloud)

Navigate to: **Job > Run > Model Timing**

**Look for**:
- Models in critical path (blocking downstream models)
- Models with high variance (inconsistent runtime)
- Models with exponential growth (runtime increasing over time)

#### C. Custom dbt Logging Macro

Add to your models for detailed timing:

```sql
-- macros/utils/log_performance.sql
{% macro log_performance(model_name, stage) %}
    {% if execute %}
        {% do log("PERF: " ~ model_name ~ " - " ~ stage ~ " - " ~ modules.datetime.datetime.now().isoformat(), info=true) %}
    {% endif %}
{% endmacro %}

-- Usage in model:
{{ log_performance('fact_evm_transfers', 'START') }}

with stage_1 as (
    {{ log_performance('fact_evm_transfers', 'STAGE_1_START') }}
    select ...
    {{ log_performance('fact_evm_transfers', 'STAGE_1_END') }}
)

{{ log_performance('fact_evm_transfers', 'END') }}
```

### 2. Cost Monitoring

#### A. Warehouse Credit Usage

```sql
-- Daily credit usage by warehouse (last 30 days)
select
    date_trunc('day', start_time) as day,
    warehouse_name,
    sum(credits_used_cloud_services) as credits,
    sum(total_elapsed_time) / 1000 / 3600 as compute_hours,
    count(*) as query_count
from snowflake.account_usage.query_history
where start_time >= dateadd(day, -30, current_timestamp)
    and warehouse_name like '%NEXT_GEN%'
group by day, warehouse_name
order by day desc, credits desc;
```

**Look for**:
- Sudden spikes in credit usage (indicates inefficiency)
- Warehouses with high credits/query ratio (oversized)
- Idle time (warehouse running without queries)

#### B. Storage Costs

```sql
-- Table storage usage (all databases)
select
    table_catalog as database_name,
    table_schema as schema_name,
    table_name,
    row_count,
    bytes / pow(1024, 3) as gb_storage,
    active_bytes / pow(1024, 3) as gb_active,
    time_travel_bytes / pow(1024, 3) as gb_time_travel,
    failsafe_bytes / pow(1024, 3) as gb_failsafe
from snowflake.account_usage.table_storage_metrics
where table_catalog in ('RAW', 'BRONZE', 'SILVER', 'GOLD', 'CORE')
order by bytes desc
limit 50;
```

**Look for**:
- Tables with high `gb_time_travel` (reduce retention if not needed)
- Tables with high `gb_failsafe` (can't reduce, but indicates churned data)
- Unused tables (zero recent queries)

#### C. Cost Per Model

```sql
-- Estimate cost per model (assuming $2/credit)
select
    regexp_substr(query_text, 'ref\\("([^"]+)"\\)', 1, 1, 'e', 1) as model_name,
    sum(credits_used_cloud_services) as total_credits,
    sum(credits_used_cloud_services) * 2.0 as estimated_cost_usd,
    count(*) as run_count,
    sum(credits_used_cloud_services) / count(*) as avg_credits_per_run
from snowflake.account_usage.query_history
where start_time >= dateadd(day, -30, current_timestamp)
    and query_text ilike '%dbt%'
group by model_name
order by total_credits desc
limit 30;
```

### 3. Data Scanning Analysis

#### A. Partition Pruning Effectiveness

```sql
-- Check if clustering is working (micro-partition pruning)
select
    query_id,
    query_text,
    partitions_scanned,
    partitions_total,
    case
        when partitions_total > 0
        then 100.0 * partitions_scanned / partitions_total
        else 0
    end as pct_partitions_scanned,
    bytes_scanned / pow(1024, 3) as gb_scanned,
    total_elapsed_time / 1000 as elapsed_seconds
from snowflake.account_usage.query_history
where start_time >= dateadd(hour, -24, current_timestamp)
    and partitions_total > 0
    and query_text ilike '%fact_evm%'
order by pct_partitions_scanned desc
limit 20;
```

**Good**: `pct_partitions_scanned < 10%` (clustering working)
**Bad**: `pct_partitions_scanned > 50%` (clustering not effective)

**Fix**: Review clustering keys, ensure queries filter on clustered columns

#### B. Table Scan Analysis

```sql
-- Find full table scans (expensive!)
select
    query_id,
    query_text,
    bytes_scanned / pow(1024, 3) as gb_scanned,
    total_elapsed_time / 1000 as elapsed_seconds,
    bytes_scanned / nullif(bytes_written, 0) as scan_to_write_ratio
from snowflake.account_usage.query_history
where start_time >= dateadd(hour, -24, current_timestamp)
    and bytes_scanned > 10 * pow(1024, 3)  -- >10GB scanned
    and query_text ilike '%dbt%'
order by bytes_scanned desc
limit 20;
```

**Look for**:
- High `scan_to_write_ratio` (>100:1 indicates inefficient filtering)
- Missing WHERE clauses on large tables
- Cartesian joins (bytes_scanned = table1_size * table2_size)

---

## Common Bottlenecks and Fixes

### Bottleneck 1: CoinGecko JSON Unpacking (RAW Layer)

**Symptom**: `raw_coingecko_metrics_snapshots` takes >30 minutes

**Cause**: JSON parsing of large VARIANT columns

**Diagnosis**:
```sql
-- Check raw table size
select
    row_count,
    bytes / pow(1024, 3) as gb_storage
from snowflake.account_usage.table_storage_metrics
where table_name = 'RAW_COINGECKO_METRICS_SNAPSHOTS';
```

**Fixes**:

**Option 1**: Incremental JSON parsing (parse only new rows)
```sql
-- raw_coingecko_metrics_snapshots.sql
-- Already incremental, but check date filtering
where extraction_date >= dateadd(day, -1, current_date)  -- Only yesterday
```

**Option 2**: Larger warehouse (temporary, for full refresh)
```sql
{{ config(
    snowflake_warehouse="NEXT_GEN_XXL"  -- Upgrade to XXL for full refresh
) }}
```

**Option 3**: Parallel processing (split by token)
```sql
-- Create separate models per token category
-- raw_coingecko_top_100.sql (top 100 tokens)
-- raw_coingecko_mid_tier.sql (next 500 tokens)
-- raw_coingecko_long_tail.sql (rest)
```

### Bottleneck 2: Hash-Based Filtering (NOT IN Subqueries)

**Symptom**: Bronze/Silver models taking >10 minutes despite small data volumes

**Cause**: `(unique_key, hash) NOT IN (subquery)` is slow for large tables

**Diagnosis**:
```sql
-- Check query plan for NOT IN
select query_id, query_text
from snowflake.account_usage.query_history
where query_text ilike '%not in%'
    and total_elapsed_time > 60000  -- >60 seconds
order by start_time desc
limit 5;

-- Get query profile
call system$get_query_profile('<query_id>');
```

**Fixes**:

**Option 1**: Use LEFT JOIN instead of NOT IN
```sql
-- Change from:
where (unique_key, hash) not in (select unique_key, hash from {{ this }})

-- To:
left join {{ this }} target
    on source.unique_key = target.unique_key
    and source.hash = target.hash
where target.unique_key is null
```

**Option 2**: Reduce lookback window (trade accuracy for speed)
```sql
-- Change from:
where (unique_key, hash) not in (
    select unique_key, hash from {{ this }}
)

-- To:
where (unique_key, hash) not in (
    select unique_key, hash from {{ this }}
    where block_date >= dateadd(day, -3, sysdate())  -- Only check recent
)
```

**Option 3**: Disable hash filtering for test mode
```sql
{% if var("test_mode", false) %}
    -- Skip hash filtering in test mode (faster, less accurate)
    where 1=1
{% else %}
    where {{ hash_based_incremental_filter(...) }}
{% endif %}
```

### Bottleneck 3: Chain-Aware Logic (existing_chains CTE)

**Symptom**: Unified layer models taking >30 minutes despite hash filtering

**Cause**: `existing_chains` CTE scans entire target table for `distinct artemis_chain_id`

**Diagnosis**:
```sql
-- Check target table size
select
    table_name,
    row_count,
    bytes / pow(1024, 3) as gb_storage
from snowflake.account_usage.table_storage_metrics
where table_name = 'FACT_EVM_TRANSACTIONS';
```

**Fixes**:

**Option 1**: Cluster by `artemis_chain_id` first
```sql
{{ config(
    cluster_by=["artemis_chain_id", "block_date"]  -- Chain first!
) }}
```

**Option 2**: Materialize existing_chains as persistent table
```sql
-- Create dim_existing_chains (updated daily)
{{ config(materialized="incremental") }}

select distinct
    artemis_chain_id,
    max(block_date) as max_block_date,
    current_timestamp as updated_at
from {{ ref("fact_evm_transactions") }}
group by artemis_chain_id;
```

**Option 3**: Use query result cache
```sql
-- existing_chains CTE will be cached for 24 hours
-- Subsequent models in same run reuse cache
-- No code change needed (automatic)
```

### Bottleneck 4: Pricing Joins (Core Layer)

**Symptom**: `fact_evm_native_transfers`, `fact_evm_token_transfers` taking >15 minutes

**Cause**: Joins to `daily_token_prices_by_*` tables on non-clustered columns

**Diagnosis**:
```sql
-- Check join performance
select
    query_id,
    query_text,
    partitions_scanned,
    partitions_total,
    bytes_scanned / pow(1024, 3) as gb_scanned
from snowflake.account_usage.query_history
where query_text ilike '%daily_token_prices%'
    and query_text ilike '%join%'
order by start_time desc
limit 5;
```

**Fixes**:

**Option 1**: Ensure clustering aligns with join keys
```sql
-- daily_token_prices_by_chain.sql
{{ config(
    cluster_by=["chain", "date", "contract_address"]  -- Match join order
) }}
```

**Option 2**: Pre-filter pricing table before join
```sql
-- Change from:
left join daily_token_prices_by_chain p
    on t.chain = p.chain
    and t.contract_address = p.contract_address
    and t.block_date = p.date

-- To:
pricing_filtered as (
    select * from daily_token_prices_by_chain
    where date >= dateadd(day, -3, sysdate())  -- Pre-filter
        and chain = 'ethereum'  -- If processing single chain
),

transfers_with_pricing as (
    select t.*, p.price
    from transfers t
    left join pricing_filtered p
        on t.contract_address = p.contract_address
        and t.block_date = p.date
)
```

**Option 3**: Materialize filtered pricing as temp table
```sql
-- Use pre-aggregated pricing view
create or replace temp table pricing_recent as
select chain, contract_address, date, price
from daily_token_prices_by_chain
where date >= dateadd(day, -7, sysdate());

-- Join to temp table (much faster)
left join pricing_recent p on ...
```

### Bottleneck 5: Window Functions (Balances)

**Symptom**: `agg_evm_address_balances` taking >60 minutes

**Cause**: Window functions with `rows unbounded preceding` on large partitions

**Diagnosis**:
```sql
-- Check balance table size and cardinality
select
    count(*) as total_rows,
    count(distinct address) as unique_addresses,
    count(distinct contract_address) as unique_contracts,
    count(distinct artemis_chain_id) as unique_chains,
    avg(total_rows / unique_addresses) as avg_rows_per_address
from agg_evm_address_balances;
```

**Fixes**:

**Option 1**: Partition window function more granularly
```sql
-- Change from:
sum(flow_raw) over (
    partition by address, contract_address, artemis_chain_id, vm_type
    order by block_date, block_number
    rows unbounded preceding
) as balance_raw

-- To (add date bucketing):
sum(flow_raw) over (
    partition by address, contract_address, artemis_chain_id, vm_type, date_trunc('month', block_date)
    order by block_date, block_number
    rows unbounded preceding
) as balance_raw_monthly
```

**Option 2**: Materialize balances incrementally (current approach is good!)
```sql
-- Already using incremental + carry-forward pattern
-- Verify lookback is minimal (3 days, not 30)
where {{ chain_aware_incremental_filter(lookback_days=3) }}
```

**Option 3**: Use larger warehouse (window functions are compute-intensive)
```sql
{{ config(
    snowflake_warehouse="NEXT_GEN_XXL"  -- 4X warehouse for balances
) }}
```

---

## Optimization Strategies

### Strategy 1: Warehouse Sizing

**Current Config**:
```yaml
# dbt_project.yml
models:
  nextgen_dbt:
    chains:
      +snowflake_warehouse: "NEXT_GEN_SM"
    core:
      +snowflake_warehouse: "NEXT_GEN_XL"
```

**Optimization**:

1. **Profile actual usage**:
```sql
-- Find models with queuing (undersized warehouse)
select
    query_id,
    query_text,
    queued_provisioning_time / 1000 as queued_seconds,
    total_elapsed_time / 1000 as total_seconds
from snowflake.account_usage.query_history
where queued_provisioning_time > 5000  -- >5 seconds queued
order by queued_provisioning_time desc;
```

2. **Right-size warehouses**:

| Warehouse Size | vCPUs | RAM | Use Case |
|---------------|-------|-----|----------|
| X-Small | 1 | 8 GB | RAW layer, small tables |
| Small | 2 | 16 GB | Bronze, Silver single chains |
| Medium | 4 | 32 GB | Gold layer, light aggregation |
| Large | 8 | 64 GB | Unified layer (multi-chain) |
| X-Large | 16 | 128 GB | Core layer (complex joins) |
| 2X-Large | 32 | 256 GB | Balances (window functions) |

3. **Dynamic warehouse sizing** (dbt macro):
```sql
-- macros/utils/get_warehouse_size.sql
{% macro get_warehouse_size() %}
    {% if var("test_mode", false) %}
        NEXT_GEN_SM  -- Small for test mode
    {% elif target.name == 'prod' %}
        NEXT_GEN_XL  -- XL for production
    {% else %}
        NEXT_GEN_MD  -- Medium for dev
    {% endif %}
{% endmacro %}

-- Usage in model:
{{ config(
    snowflake_warehouse=get_warehouse_size()
) }}
```

### Strategy 2: Clustering Optimization

**Check Clustering Health**:
```sql
-- System function to check clustering
select
    table_name,
    clustering_key,
    average_depth,
    average_overlaps,
    total_constant_partition_count
from snowflake.account_usage.automatic_clustering_history
where table_name in ('FACT_EVM_TRANSACTIONS', 'FACT_EVM_EVENTS')
    and start_time >= dateadd(day, -7, current_timestamp)
order by start_time desc;
```

**Good Clustering**:
- `average_depth` < 5
- `average_overlaps` < 10%

**Bad Clustering**:
- `average_depth` > 10 (too many micro-partitions per value)
- `average_overlaps` > 50% (partitions not well-separated)

**Fixes**:

**Option 1**: Adjust clustering keys (order matters!)
```sql
-- Bad (low-cardinality first):
cluster_by=["vm_type", "block_date"]  -- vm_type only has 3 values!

-- Good (high-cardinality first):
cluster_by=["artemis_chain_id", "block_date"]  -- 50+ chain IDs
```

**Option 2**: Add automatic clustering
```sql
-- Enable automatic re-clustering (Snowflake does it for you)
alter table CORE.EVM.fact_evm_transfers
resume recluster;

-- Check if automatic clustering is active
show tables like 'fact_evm_transfers';
-- Look for: AUTOMATIC_CLUSTERING = ON
```

**Option 3**: Manual re-clustering (expensive, use sparingly)
```sql
-- Force re-cluster (costs credits!)
alter table CORE.EVM.fact_evm_transfers recluster;
```

### Strategy 3: Incremental Strategy Tuning

**Review Incremental Performance**:
```sql
-- Compare full refresh vs incremental runtime
select
    date_trunc('day', start_time) as run_date,
    case
        when query_text ilike '%is_incremental()%' then 'incremental'
        else 'full_refresh'
    end as run_type,
    avg(total_elapsed_time) / 1000 as avg_seconds,
    count(*) as run_count
from snowflake.account_usage.query_history
where query_text ilike '%fact_evm_transfers%'
    and start_time >= dateadd(day, -30, current_timestamp)
group by run_date, run_type
order by run_date desc;
```

**Optimization**:

**Option 1**: Reduce lookback window (risky!)
```sql
-- Change from 3-day to 1-day (if data arrives quickly)
where {{ chain_aware_incremental_filter(lookback_days=1) }}
```

**Option 2**: Switch incremental strategy
```sql
-- Change from:
{{ config(incremental_strategy="merge") }}

-- To:
{{ config(
    incremental_strategy="delete+insert",  -- Faster for large updates
    unique_key="artemis_chain_id"  -- Delete entire chain, then insert
) }}
```

**Option 3**: Disable hash filtering for stable sources
```sql
-- If source data rarely changes (e.g., archived chains)
{% if var("stable_mode", false) %}
    where {{ chain_aware_incremental_filter(hash_column=none) }}
{% else %}
    where {{ chain_aware_incremental_filter(hash_column='source_row_hash') }}
{% endif %}
```

### Strategy 4: Parallelization

**Current Approach**: dbt runs models in dependency order (serial for dependent models)

**Optimization**:

**Option 1**: Increase dbt threads
```bash
# Run with 8 parallel threads (default is 4)
dbt run --threads 8 --select chains.evm.ethereum.*
```

**Option 2**: Break dependencies (enable more parallelism)
```sql
-- Example: Break gold → unified dependency
-- Instead of: unified depends on ALL gold tables
-- Create: unified_ethereum, unified_base (separate, parallel)

-- chains/evm/all/fact_evm_transactions_ethereum.sql
select * from {{ ref("gold_ethereum_transactions") }}

-- chains/evm/all/fact_evm_transactions_base.sql
select * from {{ ref("gold_base_transactions") }}

-- chains/evm/all/fact_evm_transactions.sql (final union)
select * from {{ ref("fact_evm_transactions_ethereum") }}
union all
select * from {{ ref("fact_evm_transactions_base") }}
```

**Option 3**: Use dbt Cloud or Airflow for advanced scheduling
```python
# Airflow DAG (parallel branches)
ethereum_chain = EthereumOperator()
base_chain = BaseOperator()
unified = UnifiedOperator()

[ethereum_chain, base_chain] >> unified  # Parallel chains, then unified
```

---

## Cost Optimization Checklist

### Immediate Wins (Do First)

- [ ] **Enable result caching**: Queries reuse results for 24 hours
  ```sql
  alter account set USE_CACHED_RESULT = TRUE;
  ```

- [ ] **Auto-suspend warehouses**: Stop warehouses when idle
  ```sql
  alter warehouse NEXT_GEN_XL set AUTO_SUSPEND = 60;  -- 1 minute idle
  ```

- [ ] **Right-size warehouses**: Use smallest warehouse that doesn't queue
  ```sql
  -- Monitor queuing (should be near zero)
  select warehouse_name, avg(queued_provisioning_time)
  from snowflake.account_usage.query_history
  where start_time >= dateadd(day, -7, current_timestamp)
  group by warehouse_name;
  ```

- [ ] **Reduce time travel** (for non-critical tables):
  ```sql
  -- Reduce from 1 day default to 1 hour (for dev)
  alter table RAW.ETHEREUM.raw_ethereum_transactions
  set data_retention_time_in_days = 0;
  ```

- [ ] **Use transient tables** (for staging/temp tables):
  ```sql
  -- No fail-safe (7 days after time travel), saves 25% storage
  {{ config(transient=true) }}
  ```

### Medium-Term Optimizations

- [ ] **Implement query tags**: Track costs by project/team
  ```sql
  -- macros/utils/set_query_tag.sql
  {% macro set_query_tag(model_name) %}
      alter session set query_tag = 'dbt:nextgen:{{ model_name }}';
  {% endmacro %}
  ```

- [ ] **Materialize CTEs**: Convert expensive CTEs to temp tables
  ```sql
  -- Change from:
  with expensive_cte as (select ... join ... join ...)

  -- To:
  create temp table expensive_cte as (select ... join ... join ...);
  ```

- [ ] **Partition large tables**: Split by chain or date range
  ```sql
  -- Create separate tables per chain (if unified is too large)
  -- fact_evm_transfers_ethereum
  -- fact_evm_transfers_base
  -- Then UNION via view
  ```

- [ ] **Use views for rarely-queried tables**: Save storage
  ```sql
  {{ config(materialized="view") }}  -- Instead of table
  ```

### Long-Term Optimizations

- [ ] **Implement table maintenance schedule**:
  ```sql
  -- Weekly: VACUUM to remove deleted rows
  -- Monthly: OPTIMIZE to rewrite small files
  -- Quarterly: Full refresh to reset time travel/fail-safe
  ```

- [ ] **Set up alerting on cost spikes**:
  ```sql
  -- Alert if daily cost > $100
  create or replace alert high_cost_alert
  warehouse = NEXT_GEN_SM
  schedule = '60 MINUTE'
  if (exists (
      select 1
      from snowflake.account_usage.metering_daily_history
      where date = current_date
          and credits_used > 50  -- Adjust threshold
  ))
  then call system$send_email(...);
  ```

- [ ] **Implement data lifecycle policies**:
  ```sql
  -- Archive old data (>1 year) to cheaper storage
  -- Delete test data after 7 days
  -- Aggregate historical data (daily → monthly)
  ```

---

## Performance Testing Framework

### 1. Benchmark Script

```bash
#!/bin/bash
# benchmark_models.sh

# Test 1: Test mode (30 days)
echo "Test 1: Test mode (30 days)"
time dbt run --select chains.evm.ethereum.* \
    --vars '{"test_mode": true}' \
    --profiles-dir . \
    2>&1 | tee logs/benchmark_test_mode.log

# Test 2: Full refresh (1 chain)
echo "Test 2: Full refresh (1 chain)"
time dbt run --select chains.evm.ethereum.* \
    --full-refresh \
    --profiles-dir . \
    2>&1 | tee logs/benchmark_full_refresh.log

# Test 3: Incremental (3-day lookback)
echo "Test 3: Incremental (3-day)"
time dbt run --select chains.evm.ethereum.* \
    --profiles-dir . \
    2>&1 | tee logs/benchmark_incremental.log

# Parse results
cat logs/benchmark_*.log | grep "Done\." | awk '{print $NF}'
```

### 2. Performance Regression Tests

```sql
-- Save baseline metrics
create table if not exists performance_baselines (
    test_date date,
    model_name varchar,
    rows_processed bigint,
    execution_seconds float,
    credits_used float,
    gb_scanned float
);

-- After each run, insert metrics
insert into performance_baselines
select
    current_date as test_date,
    regexp_substr(query_text, 'ref\\("([^"]+)"\\)', 1, 1, 'e', 1) as model_name,
    rows_produced,
    total_elapsed_time / 1000 as execution_seconds,
    credits_used_cloud_services as credits_used,
    bytes_scanned / pow(1024, 3) as gb_scanned
from snowflake.account_usage.query_history
where start_time >= dateadd(hour, -1, current_timestamp)
    and query_text ilike '%dbt%';

-- Compare current run to baseline (detect regressions)
select
    c.model_name,
    c.execution_seconds as current_seconds,
    b.execution_seconds as baseline_seconds,
    100.0 * (c.execution_seconds - b.execution_seconds) / b.execution_seconds as pct_change
from performance_baselines c
inner join performance_baselines b
    on c.model_name = b.model_name
    and b.test_date = (select max(test_date) from performance_baselines where test_date < current_date)
where c.test_date = current_date
    and abs(pct_change) > 20  -- Alert if >20% change
order by abs(pct_change) desc;
```

### 3. Load Testing

```bash
# Simulate production load (all chains, full data)
dbt run --select "+core.evm.*" \
    --full-refresh \
    --threads 8 \
    --vars '{"stable_mode": false}' \
    --profiles-dir .
```

---

## Recommended Monitoring Dashboard

### Key Metrics to Track

```sql
-- Daily monitoring query (run every morning)
with daily_stats as (
    select
        date_trunc('day', start_time) as run_date,
        count(*) as total_queries,
        sum(total_elapsed_time) / 1000 / 3600 as total_hours,
        sum(credits_used_cloud_services) as total_credits,
        sum(bytes_scanned) / pow(1024, 4) as total_tb_scanned,
        avg(total_elapsed_time) / 1000 as avg_seconds
    from snowflake.account_usage.query_history
    where user_name = current_user()
        and start_time >= dateadd(day, -7, current_timestamp)
        and query_text ilike '%dbt%'
    group by run_date
)

select
    run_date,
    total_queries,
    round(total_hours, 2) as compute_hours,
    round(total_credits, 2) as credits,
    round(total_credits * 2.0, 2) as est_cost_usd,  -- Adjust multiplier
    round(total_tb_scanned, 2) as tb_scanned,
    round(avg_seconds, 2) as avg_query_seconds
from daily_stats
order by run_date desc;
```

**Export to CSV** and visualize in Google Sheets, Tableau, etc.

---

## Troubleshooting Slow Runs

### Symptom: Models taking >10x longer than expected

**Diagnose**:
1. Check warehouse status: `show warehouses like 'NEXT_GEN%';`
   - Is warehouse suspended? (AUTO_SUSPEND too aggressive)
   - Is warehouse too small? (Size = XS when should be L)
2. Check for warehouse contention:
   ```sql
   select warehouse_name, count(*) as concurrent_queries
   from snowflake.account_usage.query_history
   where start_time >= dateadd(minute, -5, current_timestamp)
   group by warehouse_name;
   ```
3. Check for queuing:
   ```sql
   select avg(queued_provisioning_time) / 1000 as avg_queue_seconds
   from snowflake.account_usage.query_history
   where start_time >= dateadd(hour, -1, current_timestamp);
   ```

**Fix**: Increase warehouse size or reduce concurrency

### Symptom: Hash filtering not working (unchanged records being processed)

**Diagnose**:
```sql
-- Compare hash stability
select
    transaction_hash,
    source_row_hash,
    count(*) as hash_count,
    count(distinct source_row_hash) as unique_hashes
from bronze_ethereum_transactions
where block_date >= dateadd(day, -7, current_timestamp)
group by transaction_hash
having count(distinct source_row_hash) > 1;
```

**Fix**: Review hash computation (ensure all mutable columns included)

### Symptom: Out of memory errors

**Diagnose**:
```sql
-- Find queries hitting memory limits
select query_id, query_text, bytes_scanned / pow(1024, 3) as gb_scanned
from snowflake.account_usage.query_history
where error_message ilike '%memory%'
order by start_time desc;
```

**Fix**:
- Increase warehouse size
- Add LIMIT to CTEs
- Break query into smaller steps

---

## Next Steps

1. **Run your test_mode build** and capture logs
2. **Query Snowflake query_history** to identify top 10 slowest models
3. **Profile those models** using techniques above
4. **Apply fixes** starting with highest-impact optimizations
5. **Benchmark before/after** to measure improvement
6. **Document findings** in a new file: `agents/PERFORMANCE_RESULTS.md`

---

## Related Documentation

- [ARCHITECTURE.md](./ARCHITECTURE.md) - System design decisions impacting performance
- [PROCESS_FLOW.md](./PROCESS_FLOW.md) - Data flow and transformation details
- [OVERVIEW.md](./OVERVIEW.md) - Performance optimization features (hashing, clustering)
- [MACROS.md](./MACROS.md) - Macro documentation (incremental strategies)
