{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_transactions",
    materialized="incremental",
    unique_key="transaction_hash",
    incremental_strategy="merge",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    merge_exclude_columns=["transaction_hash", "ingested_at"],
    snowflake_warehouse='NEXTGEN_PLUME_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_PLUME_SMALL', 'NEXTGEN_PLUME_XL')],
    full_refresh=var("allow_full_refresh_chains", false),
    database="BRONZE",
    schema="PLUME",
    group="plume"
) }}

-- Bronze layer: Normalize raw transactions + address normalization + L1 fee handling + row hashing
-- Plume is an L2 (Arbitrum Nitro), so we extract L1 fees and metadata
-- Goldsky provides all values as strings (VARCHAR) in RAW, convert to proper types here
-- Uses goldsky_hex_to_number macro for consistent hex/decimal string conversion


with raw_transactions as (
    select * from {{ ref("raw_plume_transactions") }}
    where {{ build_date_cte_filter(date_column='block_timestamp', lookback_days=lookback_days) }}
),

chain_assignment as (
    select
        artemis_chain_id,
        chain,
        vm_type
    from {{ ref("gold_chains_metadata") }}
    where chain = 'plume'
        and is_current = true
),

converted_transactions as (
    select
        rt.*,
        -- Value fields
        {{ goldsky_hex_to_number('rt.value', default_value=0) }} as value_converted,
        -- Gas fields
        {{ goldsky_hex_to_number('rt.receipt_gas_used', default_value=0) }} as gas_used_converted,
        {{ goldsky_hex_to_number('rt.gas', default_value=0) }} as gas_limit_converted,
        {{ goldsky_hex_to_number('rt.gas_price', default_value=none) }} as gas_price_converted,
        {{ goldsky_hex_to_number('rt.receipt_effective_gas_price', default_value=none) }} as effective_gas_price_converted,
        -- EIP-1559 fields
        {{ goldsky_hex_to_number('rt.max_fee_per_gas', default_value=none) }} as max_fee_per_gas_converted,
        {{ goldsky_hex_to_number('rt.max_priority_fee_per_gas', default_value=none) }} as max_priority_fee_per_gas_converted,
        -- EIP-4844 blob fields
        {{ goldsky_hex_to_number('rt.max_fee_per_blob_gas', default_value=none) }} as max_fee_per_blob_gas_converted,
        -- Transaction metadata
        {{ goldsky_hex_to_number('rt.transaction_type', default_value=none) }} as tx_type_converted,
        {{ goldsky_hex_to_number('rt.nonce', default_value=none) }} as nonce_converted,
        -- L1 fee fields (L2 specific)
        {{ goldsky_hex_to_number('rt.receipt_l1_fee', default_value=none) }} as l1_fee_converted,
        {{ goldsky_hex_to_number('rt.receipt_l1_gas_used', default_value=none) }} as l1_gas_used_converted,
        {{ goldsky_hex_to_number('rt.receipt_l1_gas_price', default_value=none) }} as l1_gas_price_converted,
        {{ goldsky_hex_to_number('rt.receipt_l1_fee_scalar', default_value=none) }} as l1_fee_scalar_converted,
        {{ goldsky_hex_to_number('rt.receipt_l1_blob_base_fee', default_value=none) }} as l1_blob_base_fee_converted
    from raw_transactions rt
)

select
    ct.block_number::number(38,0) as block_number,
    ct.block_timestamp::timestamp_ntz as block_timestamp,
    ct.block_timestamp::date as block_date,
    lower(ct.transaction_hash)::varchar(16777216) as transaction_hash,
    lower(ct.from_address)::varchar(16777216) as from_address,
    lower(ct.to_address)::varchar(16777216) as to_address,
    case
        when length(ct.input) >= 10 then substring(ct.input, 1, 10)
        else null
    end::varchar(16777216) as origin_function_signature,
    (ct.value_converted::float / 1e18)::float as value,
    coalesce(ct.value_converted::varchar, '0') as value_precise_raw,
    coalesce((ct.value_converted::float / 1e18)::varchar, '0') as value_precise,
    (ct.gas_used_converted * coalesce(ct.effective_gas_price_converted, ct.gas_price_converted) / 1e18)::float as tx_fee,
    (ct.gas_used_converted * coalesce(ct.effective_gas_price_converted, ct.gas_price_converted))::varchar(16777216) as tx_fee_precise,
    {{ get_tx_success_status('ct.receipt_status') }} as tx_succeeded,
    ct.tx_type_converted::number(38,0) as tx_type,
    ct.nonce_converted::number(38,0) as nonce,
    ct.transaction_index::number(38,0) as transaction_index,
    ct.input::varchar(16777216) as input_data,
    ct.gas_price_converted::float as gas_price,
    coalesce(ct.effective_gas_price_converted, ct.gas_price_converted)::float as effective_gas_price,
    ct.gas_used_converted::number(38,0) as gas_used,
    ct.gas_limit_converted::number(38,0) as gas_limit,
    sum(ct.gas_used_converted) over (
        partition by ct.block_number
        order by ct.transaction_index
        rows between unbounded preceding and current row
    )::number(38,0) as cumulative_gas_used,
    ct.max_fee_per_gas_converted::float as max_fee_per_gas,
    ct.max_priority_fee_per_gas_converted::float as max_priority_fee_per_gas,
    -- EIP-4844 blob fields - NULL padded (not in Plume source)
    null::variant as blob_versioned_hashes,
    ct.max_fee_per_blob_gas_converted::float as max_fee_per_blob_gas,
    null::varchar(16777216) as blob_gas_used,
    null::float as blob_gas_price,
    -- Contract address created by this tx - not available in Plume Goldsky source
    null::varchar(16777216) as receipt_contract_address,
    -- Source unique ID
    ct.id::varchar(16777216) as source_unique_id,
    -- Chain-specific metadata organized by domain:
    -- l1_settlement_data: L1 settlement cost breakdown (gas, prices, scalars for L1 data posting fee)
    -- blobs: EIP-4844 blob transaction fields (pricing)
    object_construct_keep_null(
        'l1_settlement_data', object_construct_keep_null(
            'l1_fee', ct.l1_fee_converted,
            'l1_gas_used', ct.l1_gas_used_converted,
            'l1_gas_price', ct.l1_gas_price_converted,
            'l1_fee_scalar', ct.l1_fee_scalar_converted,
            'l1_blob_base_fee', ct.l1_blob_base_fee_converted,
            'l1_block_number', ct.receipt_l1_block_number
        ),
        'blobs', object_construct_keep_null(
            'max_fee_per_blob_gas', ct.max_fee_per_blob_gas_converted
        )
    ) as additional_chain_metadata,
    -- Chain metadata
    c.artemis_chain_id,
    c.chain,
    c.vm_type,
    -- Metadata
    'goldsky' as source_system,
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at,
    -- Row hash: Mutable/correctable fields only
    md5(concat_ws('|',
        coalesce(lower(ct.from_address), ''),
        coalesce(lower(ct.to_address), ''),
        coalesce(ct.value_converted::varchar, ''),
        coalesce(ct.input, ''),
        coalesce(ct.gas_used_converted::varchar, ''),
        coalesce(ct.gas_limit_converted::varchar, ''),
        {{ normalize_numeric_for_hash('ct.gas_used_converted * coalesce(ct.effective_gas_price_converted, ct.gas_price_converted) / 1e18', precision=18) }},
        coalesce((ct.gas_used_converted * coalesce(ct.effective_gas_price_converted, ct.gas_price_converted))::varchar, ''),
        coalesce(ct.gas_price_converted::varchar, ''),
        coalesce(coalesce(ct.effective_gas_price_converted, ct.gas_price_converted)::varchar, ''),
        coalesce(ct.max_fee_per_gas_converted::varchar, ''),
        coalesce(ct.max_priority_fee_per_gas_converted::varchar, ''),
        coalesce(ct.max_fee_per_blob_gas_converted::varchar, ''),
        coalesce(ct.l1_fee_converted::varchar, ''),
        coalesce(ct.l1_gas_used_converted::varchar, ''),
        coalesce(ct.l1_gas_price_converted::varchar, ''),
        coalesce(ct.l1_fee_scalar_converted::varchar, ''),
        coalesce(ct.l1_blob_base_fee_converted::varchar, ''),
        coalesce(ct.receipt_l1_block_number::varchar, '')
    )) as source_row_hash
from converted_transactions ct
cross join chain_assignment c
where {{ build_hash_based_filter('transaction_hash', hash_column='source_row_hash', lookback_days=lookback_days) }}
