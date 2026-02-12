{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_l1_transactions",
    materialized="incremental",
    unique_key="transaction_hash",
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_date')
    ],
    merge_exclude_columns=["transaction_hash", "ingested_at"],
    snowflake_warehouse='NEXTGEN_CELO_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_CELO_SMALL', 'NEXTGEN_CELO_XL')],
    database="BRONZE",
    schema="CELO"
) }}

-- Bronze layer: Historical Celo L1 transactions (blocks < 31,056,500)
-- Schema-aligned with bronze_celo_transactions for seamless UNION in Silver
-- Corrected gas_price/fee_currency data from L1 backup parquet
--
-- Missing fields vs regular bronze_celo_transactions (NULL-padded here):
-- - L2 fields (receipt_l1_*), blob fields, gateway_fee/gateway_fee_recipient
-- - receipt_contract_address, receipt_root_hash
-- fee_currency IS populated from L1 backup


with raw_l1_transactions as (
    select * from {{ ref("raw_celo_l1_transactions") }}
    {% if is_incremental() %}
        where transaction_hash not in (select transaction_hash from {{ this }})
    {% endif %}
),

chain_assignment as (
    select
        artemis_chain_id,
        chain,
        vm_type
    from {{ ref("gold_chains_metadata") }}
    where chain = 'celo'
        and is_current = true
),

converted_transactions as (
    select
        rt.*,
        {{ goldsky_hex_to_number('rt.value', default_value=0) }} as value_converted,
        {{ goldsky_hex_to_number('rt.receipt_gas_used', default_value=0) }} as gas_used_converted,
        {{ goldsky_hex_to_number('rt.gas', default_value=0) }} as gas_limit_converted,
        {{ goldsky_hex_to_number('rt.gas_price', default_value=none) }} as gas_price_converted,
        {{ goldsky_hex_to_number('rt.receipt_effective_gas_price', default_value=none) }} as effective_gas_price_converted,
        {{ goldsky_hex_to_number('rt.max_fee_per_gas', default_value=none) }} as max_fee_per_gas_converted,
        {{ goldsky_hex_to_number('rt.max_priority_fee_per_gas', default_value=none) }} as max_priority_fee_per_gas_converted,
        {{ goldsky_hex_to_number('rt.transaction_type', default_value=none) }} as tx_type_converted,
        {{ goldsky_hex_to_number('rt.nonce', default_value=none) }} as nonce_converted,
        {{ goldsky_hex_to_number('rt.transaction_index', default_value=none) }} as transaction_index_converted
    from raw_l1_transactions rt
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
    ct.transaction_index_converted::number(38,0) as transaction_index,
    ct.input::varchar(16777216) as input_data,
    ct.gas_price_converted::float as gas_price,
    coalesce(ct.effective_gas_price_converted, ct.gas_price_converted)::float as effective_gas_price,
    ct.gas_used_converted::number(38,0) as gas_used,
    ct.gas_limit_converted::number(38,0) as gas_limit,
    sum(ct.gas_used_converted) over (
        partition by ct.block_number
        order by ct.transaction_index_converted
        rows between unbounded preceding and current row
    )::number(38,0) as cumulative_gas_used,
    ct.max_fee_per_gas_converted::float as max_fee_per_gas,
    ct.max_priority_fee_per_gas_converted::float as max_priority_fee_per_gas,
    -- Fields not in L1 backup (NULL-padded for schema alignment)
    null::variant as blob_versioned_hashes,
    null::float as max_fee_per_blob_gas,
    null::varchar(16777216) as blob_gas_used,
    null::float as blob_gas_price,
    null::number(38,0) as y_parity,
    null::variant as access_list,
    null::variant as authorization_list,
    null::varchar(16777216) as r,
    null::varchar(16777216) as s,
    null::number(38,0) as v,
    null::float as fallback_price,
    null::float as l1_fee,
    -- L1 transaction metadata: fee_currency populated, rest NULL
    object_construct(
        'l1_gas_used', null,
        'l1_gas_price', null,
        'l1_fee_scalar', null,
        'l1_blob_base_fee', null,
        'l1_blob_base_fee_scalar', null,
        'l1_block_number', null,
        'l1_base_fee_scalar', null,
        'gateway_fee', null,
        'fee_currency', ct.fee_currency,
        'gateway_fee_recipient', null
    )::variant as l1_transaction_metadata,
    c.artemis_chain_id,
    c.chain,
    c.vm_type,
    'l1_parquet' as source_system,
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at,
    -- Row hash: Hash only mutable/correctable fields for change detection
    -- Only includes fields that exist in L1 backup (no empty-string padding needed —
    -- hashes are per-model, never compared across models)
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
        coalesce(ct.fee_currency, '')
    )) as source_row_hash
from converted_transactions ct
cross join chain_assignment c
where {{ build_hash_based_filter('transaction_hash', hash_column='source_row_hash', lookback_days=lookback_days) }}
