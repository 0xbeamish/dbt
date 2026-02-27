{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_transactions",
    materialized="incremental",
    unique_key="transaction_hash",
    incremental_strategy="merge",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    merge_exclude_columns=["transaction_hash", "ingested_at"],
    snowflake_warehouse='NEXTGEN_ETHEREUM_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_ETHEREUM_SMALL', 'NEXTGEN_ETHEREUM_XL')],
    full_refresh=var("allow_full_refresh_chains", false),
    database="BRONZE",
    schema="ETHEREUM",
    group="ethereum"
) }}

-- Bronze layer: Provider normalization (Flipside) + address normalization + row hashing
-- No NULL-padding: Only columns that exist in RAW are output
-- Non-universal fields (blobs, authorization_list, L1 fees) go in additional_chain_metadata VARIANT


with raw_transactions as (
    select * from {{ ref("raw_ethereum_transactions") }}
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
    where chain = 'ethereum'
        and is_current = true
)

select
    -- Core transaction fields
    block_number,
    block_timestamp,
    block_timestamp::date as block_date,  -- Computed: for clustering and optimized joins
    tx_hash as transaction_hash,  -- Standardized naming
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
    tx_position as transaction_index,  -- Standardized naming
    input_data,
    -- Gas fields (Flipside provides Gwei → convert to Wei)
    gas_price * 1e9 as gas_price,
    effective_gas_price * 1e9 as effective_gas_price,
    gas_used,
    gas_limit,
    cumulative_gas_used,
    max_fee_per_gas * 1e9 as max_fee_per_gas,
    max_priority_fee_per_gas * 1e9 as max_priority_fee_per_gas,
    -- Signature fields (real for Flipside)
    y_parity,
    access_list,
    r,
    s,
    v,
    -- Source unique ID
    fact_transactions_id as source_unique_id,
    -- Chain-specific metadata organized by domain:
    -- blobs: EIP-4844 blob transaction fields (versioned hashes, gas, pricing)
    -- eip7702_delegation_data: EIP-7702 authorization list (account abstraction delegations)
    object_construct_keep_null(
        'blobs', object_construct_keep_null(
            'blob_versioned_hashes', blob_versioned_hashes,  -- KZG commitment hashes identifying attached blobs (EIP-4844)
            'max_fee_per_blob_gas', max_fee_per_blob_gas * 1e9,  -- Max fee sender will pay per blob gas unit (EIP-4844)
            'blob_gas_used', blob_gas_used,  -- Total blob gas consumed by blob txs in this block (EIP-4844)
            'blob_gas_price', blob_gas_price * 1e9  -- Base fee per blob gas for this block (EIP-4844)
        ),
        'eip7702_delegation_data', object_construct_keep_null(
            -- Signed tuples delegating EOA code to contracts (EIP-7702)
            'authorization_list', authorization_list
        )
    ) as additional_chain_metadata,
    -- Chain metadata from dimension table (source of truth)
    c.artemis_chain_id,
    c.chain,
    c.vm_type,
    'flipside' as source_system,
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at,
    -- Row hash for change detection (mutable content fields only)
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
        coalesce(access_list::varchar, ''),
        coalesce(y_parity::varchar, ''),
        -- EIP-4844 blob fields
        coalesce(blob_gas_used::varchar, ''),
        {{ normalize_numeric_for_hash('blob_gas_price', precision=9) }},
        {{ normalize_numeric_for_hash('max_fee_per_blob_gas', precision=9) }},
        -- EIP-7702
        coalesce(authorization_list::varchar, '')
    )) as source_row_hash
from raw_transactions
cross join chain_assignment c
where {{ build_hash_based_filter('transaction_hash', hash_column='source_row_hash', lookback_days=lookback_days) }}
-- Returns hash check on incremental, 1=1 on --full-refresh
