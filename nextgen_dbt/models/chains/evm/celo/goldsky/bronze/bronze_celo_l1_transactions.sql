{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_l1_transactions",
    materialized="incremental",
    unique_key="transaction_hash",
    incremental_strategy="merge",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    merge_exclude_columns=["transaction_hash", "ingested_at"],
    snowflake_warehouse='NEXTGEN_CELO_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_CELO_SMALL', 'NEXTGEN_CELO_XL')],
    full_refresh=var("allow_full_refresh_chains", false),
    database="BRONZE",
    schema="CELO",
    group="celo"
) }}

-- Bronze layer: Historical Celo L1 transactions (blocks < 31,056,500)
-- Schema-aligned with bronze_celo_transactions for seamless UNION in Silver
-- Corrected gas_price/fee_currency data from L1 backup parquet
--
-- Missing fields vs regular bronze_celo_transactions (NULL-padded here):
-- - gateway_fee, gateway_fee_recipient (only fee_currency is available in L1 backup)
-- - receipt_contract_address
-- - source_unique_id (id field not in L1 backup)


with raw_l1_transactions as (
    select * from {{ ref("raw_celo_l1_transactions") }}
    {% if is_incremental() %}
        -- Static L1 data: RAW table filters block_number > 31056500 on incremental,
        -- which prunes all partitions (L1 ends at that block). No new rows will exist.
        -- No-op here avoids the expensive NOT IN scan against the full target table.
        where 1 = 0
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
    -- Core transaction fields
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
    -- Value conversions
    (ct.value_converted::float / 1e18)::float as value,
    coalesce(ct.value_converted::varchar, '0') as value_precise_raw,
    coalesce((ct.value_converted::float / 1e18)::varchar, '0') as value_precise,
    -- Transaction fee: gas_used * effective_gas_price (in Wei) / 1e18
    (ct.gas_used_converted * coalesce(ct.effective_gas_price_converted, ct.gas_price_converted) / 1e18)::float as tx_fee,
    (ct.gas_used_converted * coalesce(ct.effective_gas_price_converted, ct.gas_price_converted))::varchar(16777216) as tx_fee_precise,
    {{ get_tx_success_status('ct.receipt_status') }} as tx_succeeded,
    ct.tx_type_converted::number(38,0) as tx_type,
    ct.nonce_converted::number(38,0) as nonce,
    ct.transaction_index_converted::number(38,0) as transaction_index,
    ct.input::varchar(16777216) as input_data,
    -- Gas fields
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
    -- receipt_contract_address: Not in Celo parquet (Snowflake-verified). Omitted per convention.
    -- Fields not in L1 backup (NULL-padded for schema alignment with bronze_celo_transactions)
    null::varchar(16777216) as source_unique_id,  -- id field not in L1 backup
    -- Chain-specific metadata: No fee delegation fields in L1 backup parquet (Snowflake-verified)
    object_construct_keep_null(
        'chain_specific_fees', object_construct_keep_null(
            'gateway_fee', null,  -- Not in L1 backup
            'gateway_fee_recipient', null,  -- Not in L1 backup
            'fee_currency', null  -- Not in L1 parquet (Snowflake-verified)
        ),
        'blobs', null::variant
    ) as additional_chain_metadata,
    -- Chain metadata from dimension table (source of truth)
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
        coalesce(ct.max_priority_fee_per_gas_converted::varchar, '')
        -- fee_currency: phantom in L1 parquet (Snowflake-verified), omitted from hash
    )) as source_row_hash
from converted_transactions ct
cross join chain_assignment c
where {{ build_hash_based_filter('transaction_hash', hash_column='source_row_hash', lookback_days=lookback_days) }}
-- Defensive dedup: RAW view already deduplicates via QUALIFY, but a 2026-03-03 full-refresh
-- produced 2x rows due to a transient Snowflake CTAS issue where the view's QUALIFY was not
-- applied during table materialization. Belt-and-suspenders to prevent recurrence.
qualify row_number() over (partition by lower(ct.transaction_hash) order by ct.block_timestamp desc) = 1
