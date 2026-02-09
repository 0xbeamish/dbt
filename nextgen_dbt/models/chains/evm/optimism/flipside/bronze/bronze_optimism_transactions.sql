{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_transactions",
    materialized="incremental",
    unique_key="transaction_hash",
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_date')
    ],
    merge_exclude_columns=["transaction_hash", "ingested_at"],
    snowflake_warehouse='NEXT_GEN_XL',
    pre_hook=[dynamic_warehouse_prehook('NEXT_GEN_XL', 'NEXT_GEN_XL')],
    database="BRONZE",
    schema="OPTIMISM"
) }}

-- Bronze layer: Normalize raw transactions + address normalization + row hashing
-- Note: Optimism (L2) has L1 fee columns populated (unlike L1 chains)


with raw_transactions as (
    select * from {{ ref("raw_optimism_transactions") }}
    where {{ build_date_cte_filter(date_column='block_timestamp', lookback_days=lookback_days) }}
    -- Returns date filter on incremental, 1=1 on --full-refresh (when lookback_days is none)
),

chain_assignment as (
    -- Get chain metadata from dimension table (source of truth)
    select
        artemis_chain_id,
        chain,
        vm_type  -- Chain-defined attribute from dimension table
    from {{ ref("gold_chains_metadata") }}
    where chain = 'optimism'
        and is_current = true
)

select
    -- Keep same schema as RAW, only perform renames (maintain column order from CSV)
        block_number,
        block_timestamp,
        block_timestamp::date as block_date,  -- OPTIMIZATION: Add block_date early for clustering and optimized joins
        tx_hash as transaction_hash,  -- Standardized naming: transaction_hash (matches events model)
        -- Address normalization: lowercase all address columns
        lower(from_address) as from_address,
        lower(to_address) as to_address,
        origin_function_signature,
        value,
        value_precise_raw,
        value_precise,
        tx_fee,
        tx_fee_precise,
        tx_succeeded,
        tx_type,
        nonce,
        tx_position as transaction_index,  -- Standardized naming: transaction_index (matches events model)
        input_data,
        -- Gas price standardization: Convert from provider format (Gwei for Flipside) to Wei (1e18)
        -- This ensures consistent downstream logic regardless of provider format
        -- Flipside provides gas prices in Gwei (1e9), so multiply by 1e9 to get Wei
        gas_price * 1e9 as gas_price,  -- Convert Gwei to Wei (standardized unit)
        effective_gas_price * 1e9 as effective_gas_price,  -- Convert Gwei to Wei
        gas_used,
        gas_limit,
        cumulative_gas_used,
        max_fee_per_gas * 1e9 as max_fee_per_gas,  -- Convert Gwei to Wei
        max_priority_fee_per_gas * 1e9 as max_priority_fee_per_gas,  -- Convert Gwei to Wei
        -- EIP-4844 blob columns - NULL for Optimism (not supported on OP-Stack)
        null::variant as blob_versioned_hashes,
        null::float as max_fee_per_blob_gas,
        null::varchar(16777216) as blob_gas_used,
        null::float as blob_gas_price,
        y_parity,
        access_list,
        -- EIP-7702 authorization_list - NULL for Optimism (not supported)
        null::variant as authorization_list,
        r,
        s,
        v,
        fact_transactions_id,
        null as fallback_price,  -- Regular transactions don't have fallback price (genesis only)
        -- L2-specific columns (Optimism has actual L1 fees)
        l1_fee,  -- L1 data posting fee in native token units (ETH)
        -- L1 transaction metadata as VARIANT for schema compatibility
        object_construct(
            'l1_fee_precise_raw', l1_fee_precise_raw,
            'l1_fee_precise', l1_fee_precise,
            'l1_fee_scalar', l1_fee_scalar,
            'l1_gas_used', l1_gas_used,
            'l1_gas_price', l1_gas_price,
            'l1_base_fee_scalar', l1_base_fee_scalar,
            'l1_blob_base_fee', l1_blob_base_fee,
            'l1_blob_base_fee_scalar', l1_blob_base_fee_scalar,
            'mint', mint,
            'mint_precise_raw', mint_precise_raw,
            'mint_precise', mint_precise,
            'source_hash', source_hash
        ) as l1_transaction_metadata,
        -- Chain metadata from dimension table (source of truth)
        c.artemis_chain_id,  -- Immutable Artemis chain ID for PK/FK relationships (primary identifier)
        c.chain,  -- Chain name for filtering
        c.vm_type,  -- Chain-defined VM type (evm, movevm, hypercore, etc.)
        -- Metadata
        'flipside' as source_system,
        current_timestamp::timestamp_ntz as ingested_at,
        current_timestamp::timestamp_ntz as updated_at,
        -- Row hash for incremental efficiency (exclude metadata columns and unique key)
        md5(concat_ws('|',
            coalesce(lower(from_address), ''),
            coalesce(lower(to_address), ''),
            coalesce(value_precise_raw::varchar, ''),
            coalesce(input_data, ''),
            coalesce(gas_used::varchar, ''),
            coalesce(gas_limit::varchar, ''),
            {{ normalize_numeric_for_hash('tx_fee', precision=18) }},
            coalesce(tx_fee_precise::varchar, ''),
            {{ normalize_numeric_for_hash('gas_price', precision=9) }},
            {{ normalize_numeric_for_hash('effective_gas_price', precision=9) }},
            {{ normalize_numeric_for_hash('max_fee_per_gas', precision=9) }},
            {{ normalize_numeric_for_hash('max_priority_fee_per_gas', precision=9) }},
            -- EIP-4844 blob columns excluded from hash (always NULL for Optimism)
            -- authorization_list excluded from hash (always NULL for Optimism)
            coalesce(access_list::varchar, ''),
            coalesce(y_parity::varchar, ''),
            -- Include L1 fee fields in hash (L2-specific)
            {{ normalize_numeric_for_hash('l1_fee', precision=18) }},
            coalesce(l1_fee_precise_raw::varchar, ''),
            {{ normalize_numeric_for_hash('l1_gas_used', precision=0) }},
            {{ normalize_numeric_for_hash('l1_gas_price', precision=9) }}
        )) as source_row_hash
-- Reference: flipside/raw/raw_optimism_transactions.sql
from raw_transactions
cross join chain_assignment c
where {{ build_hash_based_filter('transaction_hash', hash_column='source_row_hash', lookback_days=lookback_days) }}
-- Returns hash check on incremental, 1=1 on --full-refresh
