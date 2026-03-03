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
    snowflake_warehouse='NEXTGEN_BASE_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_BASE_SMALL', 'NEXTGEN_BASE_XL')],
    database="BRONZE",
    schema="BASE",
    group="base"
) }}

-- Bronze layer: Provider normalization (Flipside) + address normalization + row hashing
-- No NULL-padding: Only columns that exist in RAW are output
-- Base (OP Stack): has standard gas_price/effective_gas_price (not Arbitrum's gas_price_bid/gas_price_paid)
-- Chain-unique fields (L1 fees, OP Stack mint/source_hash) -> additional_chain_metadata
-- Base RAW does NOT have: timeboosted, gas_price_bid, gas_price_paid, l1_block_number, gas_used_for_l1


with raw_transactions as (
    select * from {{ ref("raw_base_transactions") }}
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
    where chain = 'base'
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
    -- Gas fields: Base uses standard gas_price/effective_gas_price
    -- Flipside provides Gwei -> convert to Wei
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
    -- OP Stack-specific fields packed into VARIANT (9 L1 fee fields + 4 deposit fields)
    -- l1_settlement_data: OP Stack L1 data posting fee breakdown (l1_fee is the primary cost field;
    --   l1_gas_price, l1_gas_used, l1_fee_scalar are pre-Ecotone; l1_base_fee_scalar,
    --   l1_blob_base_fee, l1_blob_base_fee_scalar are Ecotone+)
    -- l1_to_l2_deposits_data: OP Stack deposit transaction fields (mint, source_hash)
    object_construct_keep_null(
        'l1_settlement_data', object_construct_keep_null(
            'l1_fee', l1_fee,
            'l1_fee_precise_raw', l1_fee_precise_raw,
            'l1_fee_precise', l1_fee_precise,
            'l1_fee_scalar', l1_fee_scalar,
            'l1_gas_used', l1_gas_used,
            'l1_gas_price', l1_gas_price,
            'l1_base_fee_scalar', l1_base_fee_scalar,
            'l1_blob_base_fee', l1_blob_base_fee,
            'l1_blob_base_fee_scalar', l1_blob_base_fee_scalar
        ),
        'l1_to_l2_deposits_data', object_construct_keep_null(
            'mint', mint,
            'mint_precise_raw', mint_precise_raw,
            'mint_precise', mint_precise,
            'source_hash', source_hash
        )
    ) as additional_chain_metadata,
    -- Chain metadata from dimension table (source of truth)
    c.artemis_chain_id,
    c.chain,
    c.vm_type,
    'flipside' as source_system,
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at,
    -- Row hash for change detection (includes Base-specific fields)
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
        {{ normalize_numeric_for_hash('l1_fee', precision=18) }},
        {{ normalize_numeric_for_hash('l1_gas_price', precision=9) }},
        {{ normalize_numeric_for_hash('l1_gas_used', precision=9) }},
        {{ normalize_numeric_for_hash('l1_fee_scalar', precision=9) }},
        coalesce(l1_base_fee_scalar::varchar, ''),
        coalesce(l1_blob_base_fee::varchar, ''),
        coalesce(l1_blob_base_fee_scalar::varchar, ''),
        {{ normalize_numeric_for_hash('mint', precision=18) }},
        coalesce(source_hash, '')
    )) as source_row_hash
from raw_transactions
cross join chain_assignment c
where {{ build_hash_based_filter('transaction_hash', hash_column='source_row_hash', lookback_days=lookback_days) }}
-- Returns hash check on incremental, 1=1 on --full-refresh
