-- ============================================================================
-- EVM Cross-Provider Data Validation Queries
-- ============================================================================
-- Purpose: Validate data consistency across Ethereum, Kaia, and Abstract chains
-- Date: 2025-12-30
-- Related Doc: EVM_CROSS_PROVIDER_STANDARDIZATION_ANALYSIS.md
--
-- Usage: Run these queries against GOLD.EVM.* tables to validate data quality
-- Expected runtime: 5-15 minutes for all queries (depends on data volume)
-- ============================================================================

-- ============================================================================
-- QUERY 1: Gas Price Scale Validation
-- ============================================================================
-- Purpose: Ensure gas prices are in the same scale (Wei) across all chains
-- Expected: All chains should show gas prices in Wei (1e9 to 1e11 range)
-- Red flags: If median < 1e6 Wei (Gwei scale) or > 1e15 Wei (double conversion)
-- ============================================================================

with gas_price_stats as (
    select
        c.chain,
        c.chain_type,
        count(*) as total_txns,
        count(t.gas_price) as txns_with_gas_price,
        min(t.gas_price) as min_gas_price,
        max(t.gas_price) as max_gas_price,
        avg(t.gas_price) as avg_gas_price,
        median(t.gas_price) as median_gas_price,
        stddev(t.gas_price) as stddev_gas_price
    from gold.evm.fact_evm_transactions t
    join gold.chains_metadata.chains c on t.artemis_chain_id = c.artemis_chain_id
    where t.block_date >= current_date - 7
        and t.gas_price is not null
        and t.gas_price > 0
    group by c.chain, c.chain_type
)
select
    *,
    -- Flag if gas prices are suspiciously high/low (may indicate scale error)
    case
        when avg_gas_price < 1e6 then '🔴 CRITICAL: Gas price too low (possible Gwei instead of Wei)'
        when avg_gas_price > 1e15 then '🔴 CRITICAL: Gas price too high (possible double conversion)'
        when avg_gas_price between 1e6 and 1e8 then '🟡 WARNING: Gas price unusually low'
        when avg_gas_price between 1e13 and 1e15 then '🟡 WARNING: Gas price unusually high'
        else '✅ PASS: Gas price in expected range'
    end as scale_check
from gas_price_stats
order by chain;

-- ============================================================================
-- QUERY 2: Value Field Consistency Validation
-- ============================================================================
-- Purpose: Ensure value fields are in native token units and value_precise_raw is parseable
-- Expected: value and value_precise should be consistent, value_precise_raw parseable
-- Red flags: unparseable_value_precise_raw > 0, inconsistent_value_fields > 0
-- ============================================================================

select
    c.chain,
    count(*) as total_txns,
    count(case when t.value > 0 then 1 end) as txns_with_value,
    count(case when t.value_precise_raw is null then 1 end) as null_value_precise_raw,
    count(case when try_to_number(t.value_precise_raw) is null then 1 end) as unparseable_value_precise_raw,
    count(case when t.value_precise is null then 1 end) as null_value_precise,
    -- Check if value and value_precise are consistent (allow 1% tolerance for rounding)
    count(case
        when t.value > 0
            and abs((try_to_number(t.value_precise) - t.value) / t.value) > 0.01
        then 1
    end) as inconsistent_value_fields,
    min(t.value) as min_value,
    max(t.value) as max_value,
    avg(t.value) as avg_value,
    median(t.value) as median_value,
    case
        when count(case when try_to_number(t.value_precise_raw) is null then 1 end) > 0
            then '🔴 CRITICAL: value_precise_raw contains unparseable values'
        when count(case
                when t.value > 0
                    and abs((try_to_number(t.value_precise) - t.value) / t.value) > 0.01
                then 1
            end) > 0
            then '🟡 WARNING: Some values are inconsistent between value and value_precise'
        else '✅ PASS: All value fields are consistent'
    end as value_consistency_check
from gold.evm.fact_evm_transactions t
join gold.chains_metadata.chains c on t.artemis_chain_id = c.artemis_chain_id
where t.block_date >= current_date - 7
group by c.chain
order by c.chain;

-- ============================================================================
-- QUERY 3: L1/L2 Field Population Validation
-- ============================================================================
-- Purpose: Verify L1 fee fields are NULL for L1 chains and populated for L2 chains
-- Expected: L1 chains have l1_fee NULL, L2 chains have l1_fee populated
-- Red flags: L1 chains with l1_fee populated, L2 chains with l1_fee NULL
-- ============================================================================

select
    c.chain,
    c.chain_type,
    count(*) as total_txns,
    count(t.l1_fee) as txns_with_l1_fee,
    count(t.l1_transaction_metadata) as txns_with_l1_metadata,
    -- Check for violations
    case
        when c.chain_type = 'layer-1' and count(t.l1_fee) > 0
            then '🔴 CRITICAL: L1 chain has l1_fee populated (should be NULL)'
        when c.chain_type = 'layer-2' and count(t.l1_fee) = 0
            then '🔴 CRITICAL: L2 chain has no l1_fee (should be populated)'
        when c.chain_type = 'layer-1' and count(t.l1_fee) = 0
            then '✅ PASS: L1 chain has l1_fee as NULL (correct)'
        when c.chain_type = 'layer-2' and count(t.l1_fee) > 0
            then '✅ PASS: L2 chain has l1_fee populated (correct)'
        else '🟡 WARNING: Unexpected chain_type'
    end as l1_fee_check,
    avg(t.l1_fee) as avg_l1_fee,
    median(t.l1_fee) as median_l1_fee,
    max(t.l1_fee) as max_l1_fee
from gold.evm.fact_evm_transactions t
join gold.chains_metadata.chains c on t.artemis_chain_id = c.artemis_chain_id
where t.block_date >= current_date - 7
group by c.chain, c.chain_type
order by c.chain_type, c.chain;

-- ============================================================================
-- QUERY 4: Required Fields NULL Check
-- ============================================================================
-- Purpose: Ensure required fields are never NULL
-- Expected: All NULL counts should be 0
-- Red flags: Any required field has NULL > 0
-- ============================================================================

select
    c.chain,
    count(*) as total_txns,
    -- Required fields (should always be 0)
    count(case when t.block_number is null then 1 end) as null_block_number,
    count(case when t.block_timestamp is null then 1 end) as null_block_timestamp,
    count(case when t.block_date is null then 1 end) as null_block_date,
    count(case when t.transaction_hash is null then 1 end) as null_transaction_hash,
    count(case when t.from_address is null then 1 end) as null_from_address,
    count(case when t.artemis_chain_id is null then 1 end) as null_artemis_chain_id,
    count(case when t.vm_type is null then 1 end) as null_vm_type,
    count(case when t.source_system is null then 1 end) as null_source_system,
    -- Overall health check
    case
        when count(case when t.block_number is null or t.transaction_hash is null
                        or t.from_address is null or t.artemis_chain_id is null then 1 end) > 0
            then '🔴 CRITICAL: Required fields have NULLs'
        else '✅ PASS: All required fields populated'
    end as required_fields_check
from gold.evm.fact_evm_transactions t
join gold.chains_metadata.chains c on t.artemis_chain_id = c.artemis_chain_id
where t.block_date >= current_date - 7
group by c.chain
order by c.chain;

-- ============================================================================
-- QUERY 5: Signature Field Population Check
-- ============================================================================
-- Purpose: Document which chains have signature fields
-- Expected: Ethereum ~100%, Kaia/Abstract 0%
-- Red flags: None (this is informational, Dune/Goldsky don't provide signatures)
-- ============================================================================

select
    c.chain,
    t.source_system,
    count(*) as total_txns,
    count(t.r) as txns_with_r,
    count(t.s) as txns_with_s,
    count(t.v) as txns_with_v,
    count(t.y_parity) as txns_with_y_parity,
    count(t.access_list) as txns_with_access_list,
    count(t.authorization_list) as txns_with_authorization_list,
    -- Calculate coverage percentage
    round(count(t.r)::float / count(*) * 100, 2) as pct_with_signatures,
    case
        when t.source_system = 'flipside' and count(t.r)::float / count(*) < 0.95
            then '🟡 WARNING: Flipside signature coverage < 95%'
        when t.source_system in ('dune', 'goldsky') and count(t.r) > 0
            then '🟡 WARNING: Unexpected signatures from Dune/Goldsky'
        else '✅ PASS: Signature coverage as expected'
    end as signature_check
from gold.evm.fact_evm_transactions t
join gold.chains_metadata.chains c on t.artemis_chain_id = c.artemis_chain_id
where t.block_date >= current_date - 7
group by c.chain, t.source_system
order by c.chain;

-- ============================================================================
-- QUERY 6: EIP-4844 Blob Field Population Check
-- ============================================================================
-- Purpose: Document which chains support EIP-4844 blob transactions
-- Expected: Ethereum small %, Kaia 0%, Abstract 0% or small %
-- Red flags: None (informational)
-- ============================================================================

select
    c.chain,
    count(*) as total_txns,
    count(t.blob_versioned_hashes) as txns_with_blob_hashes,
    count(t.max_fee_per_blob_gas) as txns_with_max_blob_fee,
    count(t.blob_gas_used) as txns_with_blob_gas_used,
    count(t.blob_gas_price) as txns_with_blob_gas_price,
    -- EIP-4844 was activated March 2024, so blob txns should be rare
    round(count(t.blob_versioned_hashes)::float / count(*) * 100, 4) as pct_blob_txns,
    case
        when c.chain = 'ethereum' and count(t.blob_versioned_hashes) = 0
            then '🟡 WARNING: Ethereum has no blob transactions (expected some)'
        when c.chain in ('kaia', 'abstract') and count(t.blob_versioned_hashes) > 0
            then 'ℹ️ INFO: Kaia/Abstract has blob transactions (may be normal for Abstract L2)'
        else '✅ PASS: Blob transaction distribution as expected'
    end as blob_check
from gold.evm.fact_evm_transactions t
join gold.chains_metadata.chains c on t.artemis_chain_id = c.artemis_chain_id
where t.block_date >= current_date - 7
group by c.chain
order by c.chain;

-- ============================================================================
-- QUERY 7: Cross-Chain Transaction Count Comparison
-- ============================================================================
-- Purpose: Verify all chains are ingesting data at expected rates
-- Expected: All chains have recent data (latest_date within 1 day of current_date)
-- Red flags: Missing recent days, low transaction counts
-- ============================================================================

with daily_counts as (
    select
        c.chain,
        t.block_date,
        count(*) as txn_count,
        count(distinct t.block_number) as unique_blocks,
        avg(t.gas_price) as avg_gas_price,
        sum(case when t.tx_succeeded then 1 else 0 end) as successful_txns,
        round(sum(case when t.tx_succeeded then 1 else 0 end)::float / count(*) * 100, 2) as success_rate_pct
    from gold.evm.fact_evm_transactions t
    join gold.chains_metadata.chains c on t.artemis_chain_id = c.artemis_chain_id
    where t.block_date >= current_date - 7
    group by c.chain, t.block_date
)
select
    chain,
    min(block_date) as earliest_date,
    max(block_date) as latest_date,
    sum(txn_count) as total_txns,
    avg(txn_count) as avg_daily_txns,
    sum(unique_blocks) as total_blocks,
    avg(unique_blocks) as avg_daily_blocks,
    avg(success_rate_pct) as avg_success_rate_pct,
    case
        when max(block_date) < current_date - 1
            then '🔴 CRITICAL: Data not current (missing recent days)'
        when sum(txn_count) < 1000
            then '🟡 WARNING: Low transaction count (possible data quality issue)'
        else '✅ PASS: Data looks current and healthy'
    end as data_health_check
from daily_counts
group by chain
order by chain;

-- ============================================================================
-- QUERY 8: Data Type Precision Loss Check
-- ============================================================================
-- Purpose: Detect if FLOAT precision loss is affecting large Wei values
-- Expected: pct_precision_loss near 0%
-- Red flags: pct_precision_loss > 1%
-- ============================================================================

with precision_check as (
    select
        c.chain,
        t.transaction_hash,
        t.value as value_float,
        try_to_number(t.value_precise_raw) / 1e18 as value_from_precise_raw,
        t.value_precise_raw,
        -- Calculate absolute difference
        abs(t.value - (try_to_number(t.value_precise_raw) / 1e18)) as abs_diff,
        -- Calculate relative difference (%)
        case
            when t.value > 0
                then abs((t.value - (try_to_number(t.value_precise_raw) / 1e18)) / t.value) * 100
            else 0
        end as rel_diff_pct
    from gold.evm.fact_evm_transactions t
    join gold.chains_metadata.chains c on t.artemis_chain_id = c.artemis_chain_id
    where t.block_date >= current_date - 7
        and t.value > 0
        and t.value_precise_raw is not null
        and try_to_number(t.value_precise_raw) is not null
)
select
    chain,
    count(*) as total_value_txns,
    count(case when rel_diff_pct > 0.01 then 1 end) as txns_with_precision_loss,
    round(count(case when rel_diff_pct > 0.01 then 1 end)::float / count(*) * 100, 4) as pct_precision_loss,
    max(rel_diff_pct) as max_rel_diff_pct,
    avg(rel_diff_pct) as avg_rel_diff_pct,
    case
        when count(case when rel_diff_pct > 0.01 then 1 end)::float / count(*) > 0.01
            then '🟡 WARNING: > 1% transactions show precision loss > 0.01%'
        else '✅ PASS: No significant precision loss detected'
    end as precision_check
from precision_check
group by chain
order by chain;

-- Show examples of precision loss (if any)
-- Uncomment to see specific transactions with precision loss
/*
select
    chain,
    transaction_hash,
    value_float,
    value_from_precise_raw,
    value_precise_raw,
    rel_diff_pct
from (
    select
        c.chain,
        t.transaction_hash,
        t.value as value_float,
        try_to_number(t.value_precise_raw) / 1e18 as value_from_precise_raw,
        t.value_precise_raw,
        case
            when t.value > 0
                then abs((t.value - (try_to_number(t.value_precise_raw) / 1e18)) / t.value) * 100
            else 0
        end as rel_diff_pct
    from gold.evm.fact_evm_transactions t
    join gold.chains_metadata.chains c on t.artemis_chain_id = c.artemis_chain_id
    where t.block_date >= current_date - 7
        and t.value > 0
        and t.value_precise_raw is not null
        and try_to_number(t.value_precise_raw) is not null
) subquery
where rel_diff_pct > 0.01
order by rel_diff_pct desc
limit 20;
*/

-- ============================================================================
-- QUERY 9: Transaction Fee Consistency Check
-- ============================================================================
-- Purpose: Verify tx_fee is calculated consistently across chains
-- Expected: tx_fee should equal (gas_used * effective_gas_price) / 1e18
-- Red flags: Large discrepancies in tx_fee calculation
-- ============================================================================

with fee_check as (
    select
        c.chain,
        t.transaction_hash,
        t.tx_fee as reported_tx_fee,
        (t.gas_used * t.effective_gas_price) / 1e18 as calculated_tx_fee,
        abs(t.tx_fee - ((t.gas_used * t.effective_gas_price) / 1e18)) as abs_diff,
        case
            when t.tx_fee > 0
                then abs((t.tx_fee - ((t.gas_used * t.effective_gas_price) / 1e18)) / t.tx_fee) * 100
            else 0
        end as rel_diff_pct
    from gold.evm.fact_evm_transactions t
    join gold.chains_metadata.chains c on t.artemis_chain_id = c.artemis_chain_id
    where t.block_date >= current_date - 7
        and t.tx_fee > 0
        and t.gas_used is not null
        and t.effective_gas_price is not null
)
select
    chain,
    count(*) as total_txns,
    count(case when rel_diff_pct > 1 then 1 end) as txns_with_fee_mismatch,
    round(count(case when rel_diff_pct > 1 then 1 end)::float / count(*) * 100, 4) as pct_fee_mismatch,
    max(rel_diff_pct) as max_rel_diff_pct,
    avg(rel_diff_pct) as avg_rel_diff_pct,
    case
        when count(case when rel_diff_pct > 1 then 1 end)::float / count(*) > 0.01
            then '🟡 WARNING: > 1% transactions have tx_fee calculation mismatch > 1%'
        else '✅ PASS: tx_fee calculations are consistent'
    end as fee_consistency_check
from fee_check
group by chain
order by chain;

-- ============================================================================
-- QUERY 10: Address Normalization Check
-- ============================================================================
-- Purpose: Verify all addresses are lowercased
-- Expected: All addresses should be lowercase (no uppercase letters)
-- Red flags: Any uppercase addresses found
-- ============================================================================

select
    c.chain,
    count(*) as total_txns,
    count(case when t.from_address != lower(t.from_address) then 1 end) as non_lowercase_from_address,
    count(case when t.to_address != lower(t.to_address) then 1 end) as non_lowercase_to_address,
    count(case when t.contract_address != lower(t.contract_address) then 1 end) as non_lowercase_contract_address,
    case
        when count(case when t.from_address != lower(t.from_address)
                        or t.to_address != lower(t.to_address) then 1 end) > 0
            then '🔴 CRITICAL: Found non-lowercase addresses (will break joins)'
        else '✅ PASS: All addresses are properly lowercased'
    end as address_normalization_check
from gold.evm.fact_evm_transactions t
left join gold.evm.fact_evm_events e
    on t.transaction_hash = e.transaction_hash
    and t.artemis_chain_id = e.artemis_chain_id
join gold.chains_metadata.chains c on t.artemis_chain_id = c.artemis_chain_id
where t.block_date >= current_date - 7
group by c.chain
order by c.chain;

-- ============================================================================
-- QUERY 11: Chain Metadata Consistency Check
-- ============================================================================
-- Purpose: Verify artemis_chain_id and vm_type are consistent
-- Expected: Each chain has unique artemis_chain_id, vm_type = 'evm'
-- Red flags: Multiple artemis_chain_ids per chain, vm_type != 'evm'
-- ============================================================================

select
    c.chain,
    count(distinct t.artemis_chain_id) as unique_artemis_chain_ids,
    count(distinct t.vm_type) as unique_vm_types,
    max(t.vm_type) as vm_type,
    max(t.artemis_chain_id) as artemis_chain_id,
    case
        when count(distinct t.artemis_chain_id) > 1
            then '🔴 CRITICAL: Multiple artemis_chain_ids for same chain'
        when max(t.vm_type) != 'evm'
            then '🔴 CRITICAL: vm_type is not evm'
        else '✅ PASS: Chain metadata is consistent'
    end as chain_metadata_check
from gold.evm.fact_evm_transactions t
join gold.chains_metadata.chains c on t.artemis_chain_id = c.artemis_chain_id
where t.block_date >= current_date - 7
group by c.chain
order by c.chain;

-- ============================================================================
-- QUERY 12: Block-Level Data Consistency
-- ============================================================================
-- Purpose: Verify block data is consistent across chains
-- Expected: All blocks have reasonable gas_used, gas_limit, tx_count
-- Red flags: Negative values, tx_count = 0, gas_used > gas_limit
-- ============================================================================

select
    c.chain,
    count(*) as total_blocks,
    count(case when b.gas_used > b.gas_limit then 1 end) as blocks_gas_used_exceeds_limit,
    count(case when b.tx_count = 0 then 1 end) as blocks_with_zero_txns,
    count(case when b.gas_used < 0 then 1 end) as blocks_negative_gas_used,
    count(case when b.base_fee_per_gas is null then 1 end) as blocks_missing_base_fee,
    avg(b.gas_used) as avg_gas_used,
    avg(b.gas_limit) as avg_gas_limit,
    avg(b.tx_count) as avg_tx_count,
    case
        when count(case when b.gas_used > b.gas_limit then 1 end) > 0
            then '🔴 CRITICAL: Some blocks have gas_used > gas_limit'
        when count(case when b.tx_count = 0 then 1 end)::float / count(*) > 0.05
            then '🟡 WARNING: > 5% blocks have 0 transactions (may be normal for low-activity chains)'
        else '✅ PASS: Block data looks consistent'
    end as block_consistency_check
from gold.evm.fact_evm_blocks b
join gold.chains_metadata.chains c on b.artemis_chain_id = c.artemis_chain_id
where b.block_date >= current_date - 7
group by c.chain
order by c.chain;

-- ============================================================================
-- QUERY 13: Event Log Data Consistency
-- ============================================================================
-- Purpose: Verify event log data is consistent across chains
-- Expected: All events have topic_0, contract_address is lowercased
-- Red flags: Missing topic_0, non-lowercase contract_address
-- ============================================================================

select
    c.chain,
    count(*) as total_events,
    count(case when e.topic_0 is null then 1 end) as events_missing_topic_0,
    count(case when e.contract_address is null then 1 end) as events_missing_contract_address,
    count(case when e.contract_address != lower(e.contract_address) then 1 end) as events_non_lowercase_contract,
    count(case when e.event_removed then 1 end) as events_removed,
    count(case when not e.tx_succeeded then 1 end) as events_from_failed_txns,
    case
        when count(case when e.topic_0 is null then 1 end)::float / count(*) > 0.01
            then '🟡 WARNING: > 1% events missing topic_0'
        when count(case when e.contract_address != lower(e.contract_address) then 1 end) > 0
            then '🔴 CRITICAL: Found non-lowercase contract addresses'
        else '✅ PASS: Event data looks consistent'
    end as event_consistency_check
from gold.evm.fact_evm_events e
join gold.chains_metadata.chains c on e.artemis_chain_id = c.artemis_chain_id
where e.block_date >= current_date - 7
group by c.chain
order by c.chain;

-- ============================================================================
-- END OF VALIDATION QUERIES
-- ============================================================================
--
-- Summary of Expected Results:
--
-- ✅ PASS queries:
--   - Query 1: Gas prices in Wei range (1e9 - 1e11)
--   - Query 2: Value fields consistent and parseable
--   - Query 3: L1 chains have l1_fee NULL, L2 chains have l1_fee populated
--   - Query 4: All required fields populated (no NULLs)
--   - Query 8: < 1% precision loss
--   - Query 9: tx_fee calculations consistent
--   - Query 10: All addresses lowercased
--   - Query 11: Chain metadata consistent
--   - Query 12: Block data consistent
--   - Query 13: Event data consistent
--
-- ℹ️ INFO queries (informational, no pass/fail):
--   - Query 5: Signature coverage (Ethereum high, Kaia/Abstract 0%)
--   - Query 6: Blob transaction distribution
--
-- 🟡 WARNING queries (require investigation but may be acceptable):
--   - Any query showing < 5% anomalies
--
-- 🔴 CRITICAL queries (require immediate attention):
--   - Any query showing scale errors, missing required fields, or > 5% anomalies
--
-- ============================================================================
