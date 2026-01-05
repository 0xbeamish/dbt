```sql
-- Diagnostic Query: Verify Block Field Immutability
-- Purpose: Check if "immutable" blockchain fields have changed for the same block_number
-- Expected Result: Zero rows (no changes to immutable fields)
-- 
-- This query identifies blocks where immutable fields have different values,
-- which would indicate either:
-- 1. Data quality issues (upstream corrections to immutable fields - should never happen)
-- 2. Our assumption about immutability is incorrect
--
-- Usage: Replace <TABLE_NAME> with your table (e.g., BRONZE.ETHEREUM.bronze_ethereum_blocks)
--        Or use DBT: dbt run-operation run_query --args '{sql: "SELECT * FROM {{ ref(\"bronze_ethereum_blocks\") }}"}' | head -20

with block_versions as (
    select
        block_number,
        count(distinct block_hash) as distinct_block_hashes,
        count(distinct block_timestamp) as distinct_timestamps,
        count(distinct network) as distinct_networks,
        count(distinct mix_hash) as distinct_mix_hashes,
        count(distinct extra_data) as distinct_extra_data,
        count(distinct parent_hash) as distinct_parent_hashes,
        count(distinct difficulty) as distinct_difficulties,
        count(distinct sha3_uncles) as distinct_sha3_uncles,
        count(distinct nonce) as distinct_nonces,
        count(distinct receipts_root) as distinct_receipts_roots,
        count(distinct state_root) as distinct_state_roots,
        count(distinct transactions_root) as distinct_transactions_roots,
        count(distinct logs_bloom) as distinct_logs_blooms,
        count(distinct parent_beacon_block_root) as distinct_parent_beacon_roots,
        count(distinct withdrawals_root) as distinct_withdrawals_roots,
        count(distinct requests_hash) as distinct_requests_hashes,
        -- Track which values changed
        array_agg(distinct block_hash) within group (order by block_hash) as block_hash_values,
        array_agg(distinct block_timestamp) within group (order by block_timestamp) as timestamp_values,
        array_agg(distinct mix_hash) within group (order by mix_hash) as mix_hash_values,
        max(updated_at) as last_updated,
        count(*) as total_versions
    from BRONZE.ETHEREUM.bronze_ethereum_blocks  -- Replace with your table (e.g., BRONZE.KAIA.bronze_kaia_blocks for Kaia)
    group by block_number
    having 
        distinct_block_hashes > 1
        or distinct_timestamps > 1
        or distinct_networks > 1
        or distinct_mix_hashes > 1
        or distinct_extra_data > 1
        or distinct_parent_hashes > 1
        or distinct_difficulties > 1
        or distinct_sha3_uncles > 1
        or distinct_nonces > 1
        or distinct_receipts_roots > 1
        or distinct_state_roots > 1
        or distinct_transactions_roots > 1
        or distinct_logs_blooms > 1
        or distinct_parent_beacon_roots > 1
        or distinct_withdrawals_roots > 1
        or distinct_requests_hashes > 1
)

select
    block_number,
    total_versions,
    last_updated,
    -- Show which fields changed (concatenate for readability)
    concat_ws(', ',
        case when distinct_block_hashes > 1 then 'BLOCK_HASH' else null end,
        case when distinct_timestamps > 1 then 'BLOCK_TIMESTAMP' else null end,
        case when distinct_networks > 1 then 'NETWORK' else null end,
        case when distinct_mix_hashes > 1 then 'MIX_HASH' else null end,
        case when distinct_extra_data > 1 then 'EXTRA_DATA' else null end,
        case when distinct_parent_hashes > 1 then 'PARENT_HASH' else null end,
        case when distinct_difficulties > 1 then 'DIFFICULTY' else null end,
        case when distinct_sha3_uncles > 1 then 'SHA3_UNCLES' else null end,
        case when distinct_nonces > 1 then 'NONCE' else null end,
        case when distinct_receipts_roots > 1 then 'RECEIPTS_ROOT' else null end,
        case when distinct_state_roots > 1 then 'STATE_ROOT' else null end,
        case when distinct_transactions_roots > 1 then 'TRANSACTIONS_ROOT' else null end,
        case when distinct_logs_blooms > 1 then 'LOGS_BLOOM' else null end,
        case when distinct_parent_beacon_roots > 1 then 'PARENT_BEACON_BLOCK_ROOT' else null end,
        case when distinct_withdrawals_roots > 1 then 'WITHDRAWALS_ROOT' else null end,
        case when distinct_requests_hashes > 1 then 'REQUESTS_HASH' else null end
    ) as changed_fields,
    -- Show actual values for debugging
    block_hash_values,
    timestamp_values,
    mix_hash_values
from block_versions
order by block_number desc
limit 100;

-- Expected Result: 0 rows
-- If rows are returned, investigate:
-- 1. Check if Flipside is correcting immutable fields (data quality issue)
-- 2. Verify our understanding of blockchain immutability
-- 3. Consider if these fields should be included in source_row_hash after all
```

---

## 2. Transactions Immutability Check

```sql
-- Diagnostic Query: Verify Transaction Field Immutability
-- Purpose: Check if "immutable" blockchain fields have changed for the same transaction_hash
-- Expected Result: Zero rows (no changes to immutable fields)
-- 
-- This query identifies transactions where immutable fields have different values,
-- which would indicate either:
-- 1. Data quality issues (upstream corrections to immutable fields - should never happen)
-- 2. Our assumption about immutability is incorrect
--
-- Usage: Replace with your table (e.g., BRONZE.ETHEREUM.bronze_ethereum_transactions)

with transaction_versions as (
    select
        transaction_hash,
        count(distinct block_number) as distinct_block_numbers,
        count(distinct block_timestamp) as distinct_timestamps,
        count(distinct transaction_index) as distinct_transaction_indices,
        count(distinct tx_succeeded) as distinct_tx_succeeded,
        count(distinct nonce) as distinct_nonces,
        count(distinct tx_type) as distinct_tx_types,
        count(distinct r) as distinct_r,
        count(distinct s) as distinct_s,
        count(distinct v) as distinct_v,
        count(distinct origin_function_signature) as distinct_origin_function_signatures,
        -- Track which values changed
        array_agg(distinct block_number) within group (order by block_number) as block_number_values,
        array_agg(distinct block_timestamp) within group (order by block_timestamp) as timestamp_values,
        array_agg(distinct nonce) within group (order by nonce) as nonce_values,
        max(updated_at) as last_updated,
        count(*) as total_versions
    from BRONZE.ETHEREUM.bronze_ethereum_transactions  -- REPLACE WITH YOUR TABLE
    group by transaction_hash
    having 
        distinct_block_numbers > 1
        or distinct_timestamps > 1
        or distinct_transaction_indices > 1
        or distinct_tx_succeeded > 1
        or distinct_nonces > 1
        or distinct_tx_types > 1
        or distinct_r > 1
        or distinct_s > 1
        or distinct_v > 1
        or distinct_origin_function_signatures > 1
)

select
    transaction_hash,
    total_versions,
    last_updated,
    -- Show which fields changed (concatenate for readability)
    concat_ws(', ',
        case when distinct_block_numbers > 1 then 'BLOCK_NUMBER' else null end,
        case when distinct_timestamps > 1 then 'BLOCK_TIMESTAMP' else null end,
        case when distinct_transaction_indices > 1 then 'TRANSACTION_INDEX' else null end,
        case when distinct_tx_succeeded > 1 then 'TX_SUCCEEDED' else null end,
        case when distinct_nonces > 1 then 'NONCE' else null end,
        case when distinct_tx_types > 1 then 'TX_TYPE' else null end,
        case when distinct_r > 1 then 'R' else null end,
        case when distinct_s > 1 then 'S' else null end,
        case when distinct_v > 1 then 'V' else null end,
        case when distinct_origin_function_signatures > 1 then 'ORIGIN_FUNCTION_SIGNATURE' else null end
    ) as changed_fields,
    -- Show actual values for debugging
    block_number_values,
    timestamp_values, 
    nonce_values
from transaction_versions
order by transaction_hash desc
limit 100;

-- Expected Result: 0 rows
-- If rows are returned, investigate:
-- 1. Check if Flipside is correcting immutable fields (data quality issue)
-- 2. Verify our understanding of transaction immutability
-- 3. Consider if these fields should be included in source_row_hash after all
```

---

## 3. Events Immutability Check

```sql
-- Diagnostic Query: Verify Event Field Immutability
-- Purpose: Check if "immutable" blockchain fields have changed for the same (transaction_hash, event_index)
-- Expected Result: Zero rows (no changes to immutable fields)
-- 
-- This query identifies events where immutable fields have different values,
-- which would indicate either:
-- 1. Data quality issues (upstream corrections to immutable fields - should never happen)
-- 2. Our assumption about immutability is incorrect
--
-- Usage: Replace with your table (e.g., BRONZE.ETHEREUM.bronze_ethereum_events)

with event_versions as (
    select
        transaction_hash,
        event_index,
        count(distinct block_number) as distinct_block_numbers,
        count(distinct block_timestamp) as distinct_timestamps,
        count(distinct transaction_index) as distinct_transaction_indices,
        count(distinct event_removed) as distinct_event_removed,
        count(distinct tx_succeeded) as distinct_tx_succeeded,
        count(distinct origin_function_signature) as distinct_origin_function_signatures,
        -- Track which values changed
        array_agg(distinct block_number) within group (order by block_number) as block_number_values,
        array_agg(distinct block_timestamp) within group (order by block_timestamp) as timestamp_values,
        array_agg(distinct transaction_index) within group (order by transaction_index) as transaction_index_values,
        max(updated_at) as last_updated,
        count(*) as total_versions
    from BRONZE.ETHEREUM.bronze_ethereum_events  -- REPLACE WITH YOUR TABLE
    group by transaction_hash, event_index
    having 
        distinct_block_numbers > 1
        or distinct_timestamps > 1
        or distinct_transaction_indices > 1
        or distinct_event_removed > 1
        or distinct_tx_succeeded > 1
        or distinct_origin_function_signatures > 1
)

select
    transaction_hash,
    event_index,
    total_versions,
    last_updated,
    -- Show which fields changed (concatenate for readability)
    concat_ws(', ',
        case when distinct_block_numbers > 1 then 'BLOCK_NUMBER' else null end,
        case when distinct_timestamps > 1 then 'BLOCK_TIMESTAMP' else null end,
        case when distinct_transaction_indices > 1 then 'TRANSACTION_INDEX' else null end,
        case when distinct_event_removed > 1 then 'EVENT_REMOVED' else null end,
        case when distinct_tx_succeeded > 1 then 'TX_SUCCEEDED' else null end,
        case when distinct_origin_function_signatures > 1 then 'ORIGIN_FUNCTION_SIGNATURE' else null end
    ) as changed_fields,
    -- Show actual values for debugging
    block_number_values,
    timestamp_values,
    transaction_index_values
from event_versions
order by transaction_hash desc, event_index desc
limit 100;

-- Expected Result: 0 rows
-- If rows are returned, investigate:
-- 1. Check if Flipside is correcting immutable fields (data quality issue)
-- 2. Verify our understanding of event immutability
-- 3. Consider if these fields should be included in source_row_hash after all
```

---

## 4. Traces Immutability Check

```sql
-- Diagnostic Query: Verify Trace Field Immutability
-- Purpose: Check if "immutable" blockchain fields have changed for the same (transaction_hash, trace_index)
-- Expected Result: Zero rows (no changes to immutable fields)
-- 
-- This query identifies traces where immutable fields have different values,
-- which would indicate either:
-- 1. Data quality issues (upstream corrections to immutable fields - should never happen)
-- 2. Our assumption about immutability is incorrect
--
-- Usage: Replace with your table (e.g., BRONZE.ETHEREUM.bronze_ethereum_traces)

with trace_versions as (
    select
        transaction_hash,
        trace_index,
        count(distinct block_number) as distinct_block_numbers,
        count(distinct block_timestamp) as distinct_timestamps,
        count(distinct transaction_index) as distinct_transaction_indices,
        count(distinct identifier) as distinct_identifiers,
        count(distinct sub_traces) as distinct_sub_traces,
        count(distinct tx_succeeded) as distinct_tx_succeeded,
        count(distinct trace_succeeded) as distinct_trace_succeeded,
        count(distinct error_reason) as distinct_error_reasons,
        count(distinct revert_reason) as distinct_revert_reasons,
        count(distinct origin_function_signature) as distinct_origin_function_signatures,
        -- Track which values changed
        array_agg(distinct block_number) within group (order by block_number) as block_number_values,
        array_agg(distinct block_timestamp) within group (order by block_timestamp) as timestamp_values,
        array_agg(distinct identifier) within group (order by identifier) as identifier_values,
        max(updated_at) as last_updated,
        count(*) as total_versions
    from BRONZE.ETHEREUM.bronze_ethereum_traces  -- REPLACE WITH YOUR TABLE
    group by transaction_hash, trace_index
    having 
        distinct_block_numbers > 1
        or distinct_timestamps > 1
        or distinct_transaction_indices > 1
        or distinct_identifiers > 1
        or distinct_sub_traces > 1
        or distinct_tx_succeeded > 1
        or distinct_trace_succeeded > 1
        or distinct_error_reasons > 1
        or distinct_revert_reasons > 1
        or distinct_origin_function_signatures > 1
)

select
    transaction_hash,
    trace_index,
    total_versions,
    last_updated,
    -- Show which fields changed (concatenate for readability)
    concat_ws(', ',
        case when distinct_block_numbers > 1 then 'BLOCK_NUMBER' else null end,
        case when distinct_timestamps > 1 then 'BLOCK_TIMESTAMP' else null end,
        case when distinct_transaction_indices > 1 then 'TRANSACTION_INDEX' else null end,
        case when distinct_identifiers > 1 then 'IDENTIFIER' else null end,
        case when distinct_sub_traces > 1 then 'SUB_TRACES' else null end,
        case when distinct_tx_succeeded > 1 then 'TX_SUCCEEDED' else null end,
        case when distinct_trace_succeeded > 1 then 'TRACE_SUCCEEDED' else null end,
        case when distinct_error_reasons > 1 then 'ERROR_REASON' else null end,
        case when distinct_revert_reasons > 1 then 'REVERT_REASON' else null end,
        case when distinct_origin_function_signatures > 1 then 'ORIGIN_FUNCTION_SIGNATURE' else null end
    ) as changed_fields,
    -- Show actual values for debugging
    block_number_values,
    timestamp_values,
    identifier_values
from trace_versions
order by transaction_hash desc, trace_index desc
limit 100;

-- Expected Result: 0 rows
-- If rows are returned, investigate:
-- 1. Check if Flipside is correcting immutable fields (data quality issue)
-- 2. Verify our understanding of trace immutability
-- 3. Consider if these fields should be included in source_row_hash after all
```

---

## Summary

These diagnostic queries verify that our immutability assumptions are correct. If any query returns rows, it indicates:

1. **Data Quality Issue**: Upstream provider is correcting fields that should be immutable
2. **Incorrect Assumption**: Our understanding of blockchain immutability needs revision
3. **Hash Strategy Review**: Fields we excluded from the hash may actually be mutable

**Best Practice**: Run these queries periodically (e.g., monthly) to catch data quality issues early and validate our hash strategy.