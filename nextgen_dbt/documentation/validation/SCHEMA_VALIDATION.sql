-- Schema Validation Queries for Abstract Chain Migration
-- Useful reference for validating schema alignment during chain migrations
-- 
-- Purpose:
-- 1. Compare schema between new chain and reference chain (Ethereum)
-- 2. Test UNION ALL compatibility before adding to unified layer
--
-- Usage:
-- Run these queries in Snowflake to validate schema alignment before adding
-- a new chain to the unified EVM layer (fact_evm_blocks, fact_evm_transactions, etc.)

-- ============================================================================
-- 1. Schema Comparison: Compare data types between Abstract and Ethereum
-- ============================================================================
-- This query identifies any schema mismatches that would prevent UNION ALL
WITH abstract_cols AS (
    SELECT 
        column_name,
        data_type,
        numeric_precision,
        numeric_scale,
        ordinal_position
    FROM INFORMATION_SCHEMA.COLUMNS
    WHERE table_catalog = 'GOLD'
        AND table_schema = 'ABSTRACT'
        AND table_name = 'FACT_BLOCKS'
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
        AND table_name = 'FACT_BLOCKS'
)
SELECT 
    'Schema Comparison - FACT_BLOCKS' as check_type,
    COALESCE(a.column_name, e.column_name) as column_name,
    a.data_type as abstract_type,
    a.numeric_precision as abstract_precision,
    a.numeric_scale as abstract_scale,
    e.data_type as ethereum_type,
    e.numeric_precision as ethereum_precision,
    e.numeric_scale as ethereum_scale,
    CASE 
        WHEN a.data_type = e.data_type 
            AND COALESCE(a.numeric_precision, 0) = COALESCE(e.numeric_precision, 0)
            AND COALESCE(a.numeric_scale, 0) = COALESCE(e.numeric_scale, 0)
        THEN 'MATCH' 
        ELSE 'MISMATCH' 
    END as status,
    a.ordinal_position as abstract_position,
    e.ordinal_position as ethereum_position
FROM abstract_cols a
FULL OUTER JOIN ethereum_cols e
    ON a.column_name = e.column_name
ORDER BY COALESCE(a.ordinal_position, e.ordinal_position);

-- ============================================================================
-- 2. UNION ALL Compatibility Test
-- ============================================================================
-- This query directly tests UNION ALL compatibility between chains
-- If this succeeds, the unified layer UNION ALL should also succeed
-- If it fails, Snowflake will indicate which column and position has the mismatch
SELECT 
    block_number,
    block_hash,
    block_timestamp,
    block_date,
    network,
    tx_count,
    size,
    miner,
    mix_hash,
    extra_data,
    parent_hash,
    gas_used,
    gas_limit,
    base_fee_per_gas,
    blob_gas_used,
    excess_blob_gas,
    difficulty,
    sha3_uncles,
    uncle_blocks,
    nonce,
    receipts_root,
    state_root,
    transactions_root,
    logs_bloom,
    parent_beacon_block_root,
    withdrawals,
    withdrawals_root,
    requests_hash,
    builder_name,
    builder_censors,
    builder_entity,
    builder_category,
    block_burn,
    artemis_chain_id,
    vm_type,
    source_system,
    ingested_at,
    updated_at,
    source_row_hash
FROM GOLD.ETHEREUM.fact_blocks
UNION ALL
SELECT 
    block_number,
    block_hash,
    block_timestamp,
    block_date,
    network,
    tx_count,
    size,
    miner,
    mix_hash,
    extra_data,
    parent_hash,
    gas_used,
    gas_limit,
    base_fee_per_gas,
    blob_gas_used,
    excess_blob_gas,
    difficulty,
    sha3_uncles,
    uncle_blocks,
    nonce,
    receipts_root,
    state_root,
    transactions_root,
    logs_bloom,
    parent_beacon_block_root,
    withdrawals,
    withdrawals_root,
    requests_hash,
    builder_name,
    builder_censors,
    builder_entity,
    builder_category,
    block_burn,
    artemis_chain_id,
    vm_type,
    source_system,
    ingested_at,
    updated_at,
    source_row_hash
FROM GOLD.KAIA.fact_blocks
UNION ALL
SELECT 
    block_number,
    block_hash,
    block_timestamp,
    block_date,
    network,
    tx_count,
    size,
    miner,
    mix_hash,
    extra_data,
    parent_hash,
    gas_used,
    gas_limit,
    base_fee_per_gas,
    blob_gas_used,
    excess_blob_gas,
    difficulty,
    sha3_uncles,
    uncle_blocks,
    nonce,
    receipts_root,
    state_root,
    transactions_root,
    logs_bloom,
    parent_beacon_block_root,
    withdrawals,
    withdrawals_root,
    requests_hash,
    builder_name,
    builder_censors,
    builder_entity,
    builder_category,
    block_burn,
    artemis_chain_id,
    vm_type,
    source_system,
    ingested_at,
    updated_at,
    source_row_hash
FROM GOLD.ABSTRACT.fact_blocks
LIMIT 100;

-- Column reference (if UNION ALL error indicates column position):
-- 1. block_number, 2. block_hash, 3. block_timestamp, 4. block_date, 5. network
-- 6. tx_count, 7. size, 8. miner, 9. mix_hash, 10. extra_data
-- 11. parent_hash, 12. gas_used, 13. gas_limit, 14. base_fee_per_gas, 15. blob_gas_used
-- 16. excess_blob_gas, 17. difficulty, 18. sha3_uncles, 19. uncle_blocks, 20. nonce
-- 21. receipts_root, 22. state_root, 23. transactions_root, 24. logs_bloom, 25. parent_beacon_block_root
-- 26. withdrawals, 27. withdrawals_root, 28. requests_hash, 29. builder_name, 30. builder_censors
-- 31. builder_entity, 32. builder_category, 33. block_burn, 34. artemis_chain_id, 35. vm_type
-- 36. source_system, 37. ingested_at, 38. updated_at, 39. source_row_hash

