{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_traces",
    materialized="incremental",
    unique_key="block_date",
    incremental_strategy="delete+insert",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    post_hook=["{{ set_clustering_key(['block_date']) }}"],
    snowflake_warehouse='NEXTGEN_MANTLE_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_MANTLE_SMALL', 'NEXTGEN_MANTLE_2XL')],
    full_refresh=var("allow_full_refresh_chains", false),
    database="BRONZE",
    schema="MANTLE",
    group="mantle"
) }}

-- Bronze layer: Normalize raw traces + address normalization + row hashing
-- Schema alignment: Map Dune columns to standardized schema
-- Transformations: LOWER(), CONVERT_TIMEZONE(), value conversions, trace_index computation
--
-- PRECISION (Mantle deviation from kaia): Use VALUE_BINARY (hex uint256) → NUMBER(38,0)
-- via try_to_number(ltrim(hex,'0'), repeat('X', len)). Dune's FLOAT VALUE column is kept
-- only in RAW for provenance; Bronze does NOT read it. Matches dispatch hard rule.

with raw_traces as (
    select * from {{ ref("raw_mantle_traces") }}
    where {{ build_date_cte_filter(
        date_column='BLOCK_DATE',
        lookback_days=lookback_days
    ) }}
),

chain_assignment as (
    select
        artemis_chain_id,
        chain,
        vm_type
    from {{ ref("gold_chains_metadata") }}
    where chain = 'mantle'
        and is_current = true
),

-- Precompute hex→number conversion for Dune's VALUE_BINARY field (uint256 wei).
-- Snowflake's hex format string 'X...' is capped at 38 chars; strip leading zeros first.
converted_values as (
    select
        *,
        try_to_number(
            nullif(ltrim(nullif(trim(VALUE_BINARY), ''), '0'), ''),
            repeat('X', greatest(length(nullif(ltrim(nullif(trim(VALUE_BINARY), ''), '0'), '')), 1))
        ) as value_wei
    from raw_traces
),

traces_with_hash as (
    select
        rt.BLOCK_NUMBER::number(38,0) as block_number,
        CONVERT_TIMEZONE('America/Los_Angeles', 'UTC', rt.BLOCK_TIME)::timestamp_ntz(9) as block_timestamp,
        rt.BLOCK_DATE::date as block_date,
        lower(rt.TX_HASH_HEX)::varchar(16777216) as transaction_hash,
        rt.TX_INDEX::number(38,0) as transaction_index,
        lower(rt.FROM_HEX)::varchar(16777216) as from_address,
        lower(rt.TO_HEX)::varchar(16777216) as to_address,
        rt.INPUT_HEX::varchar(16777216) as input,
        rt.OUTPUT_HEX::varchar(16777216) as output,
        rt.TYPE::varchar(16777216) as type,
        -- Serialize TRACE_ADDRESS (ARRAY/VARIANT) to VARCHAR for gold consumption
        rt.TRACE_ADDRESS::varchar(16777216) as identifier,
        rt.SUB_TRACES::number(18,0) as sub_traces,
        -- Value: NUMBER(38,0) wei → native MNT (float for display only)
        (coalesce(rt.value_wei, 0)::float / 1e18)::float as value,
        rt.value_wei as value_precise_raw,  -- NUMBER(38,0) Wei (precision source of truth)
        -- Use NUMBER(38,18) division to avoid FLOAT round-trip precision loss.
        coalesce((rt.value_wei::decimal(38,0) / pow(10, 18))::decimal(38,18)::varchar, '0') as value_precise,
        rt.VALUE_BINARY::varchar(16777216) as value_hex,
        rt.GAS::number(38,0) as gas,
        rt.GAS_USED::number(38,0) as gas_used,
        lower(rt.TX_FROM_HEX)::varchar(16777216) as tx_from_address,
        lower(rt.TX_TO_HEX)::varchar(16777216) as tx_to_address,
        null::varchar(16777216) as origin_function_signature,
        rt.SUCCESS::boolean as trace_succeeded,
        rt.ERROR::varchar(16777216) as error_reason,
        rt.REVERT_REASON::varchar(16777216) as revert_reason,
        rt.TX_SUCCESS::boolean as tx_succeeded,
        md5(concat(lower(rt.TX_HASH_HEX), '|', rt.TRACE_ADDRESS::varchar)) as source_unique_id,
        -- Pack trace-specific fields not in Gold schema into VARIANT
        object_construct_keep_null(
            'trace_details', object_construct_keep_null(
                'call_type', rt.CALL_TYPE,
                'address', lower(rt.ADDRESS_HEX),
                'code', rt.CODE_HEX,
                'refund_address', lower(rt.REFUND_ADDRESS_HEX)
            )
        )::variant as additional_chain_metadata,
        c.artemis_chain_id,
        c.chain,
        c.vm_type,
        'dune' as source_system,
        current_timestamp::timestamp_ntz as ingested_at,
        current_timestamp::timestamp_ntz as updated_at,
        md5(concat_ws('|',
            coalesce(lower(rt.FROM_HEX), ''),
            coalesce(lower(rt.TO_HEX), ''),
            coalesce(rt.VALUE_BINARY::varchar, ''),
            coalesce(rt.INPUT_HEX, ''),
            coalesce(rt.OUTPUT_HEX, ''),
            coalesce(rt.TYPE, ''),
            coalesce(rt.GAS::varchar, ''),
            coalesce(rt.GAS_USED::varchar, '')
        )) as source_row_hash
    from converted_values rt
    cross join chain_assignment c
),

-- trace_index: Compute via ROW_NUMBER on JSON-parsed TRACE_ADDRESS.
-- identifier is a JSON array string like "[0, 1, 2]"; parse to ARRAY for numeric sort
-- (string sort misorders multi-digit indices: [0,1,10] < [0,1,2] lexicographically).
traces_with_index as (
    select
        *,
        row_number() over (
            partition by transaction_hash
            order by coalesce(try_parse_json(identifier), parse_json('[]'))
        )::number(19,0) as trace_index
    from traces_with_hash
)

select
    block_number,
    block_timestamp,
    block_date,
    transaction_hash,
    transaction_index,
    trace_index,
    from_address,
    to_address,
    input,
    output,
    type,
    identifier,
    sub_traces,
    value,
    value_precise_raw,
    value_precise,
    value_hex,
    gas,
    gas_used,
    tx_from_address,
    tx_to_address,
    origin_function_signature,
    trace_succeeded,
    error_reason,
    revert_reason,
    tx_succeeded,
    source_unique_id,
    additional_chain_metadata,
    artemis_chain_id,
    chain,
    vm_type,
    source_system,
    ingested_at,
    updated_at,
    source_row_hash
from traces_with_index
