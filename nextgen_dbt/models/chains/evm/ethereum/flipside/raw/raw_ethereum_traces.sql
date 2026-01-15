{% set lookback_days = var('lookback_days', 3) %}

{{ config(
    alias="fact_traces",
    materialized="incremental",
    unique_key=["tx_hash", "trace_index"],
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_timestamp')
    ],
    snowflake_warehouse='NEXTGEN_ETHEREUM_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_ETHEREUM_SMALL', 'NEXTGEN_ETHEREUM_XL')],
    database="RAW",
    schema="ETHEREUM"
) }}

-- RAW layer: Incremental table over Flipside source with explicit type enforcement
-- Explicitly list columns to prevent schema drift and force errors on upstream changes
-- Incremental: 5-day lookback to ensure data availability
-- Test mode: Use --vars '{"test_mode": true}' to limit data to last 14 days
--            Or override with --vars '{"test_mode": true, "test_start_date": "2024-01-01", "test_end_date": "2024-01-02"}'


-- Column order matches Flipside fact_traces schema exactly
-- Explicit type casting to enforce schema contract from Flipside
select
    block_number::number(38,0) as block_number,
    block_timestamp::timestamp_ntz(9) as block_timestamp,
    tx_hash::varchar(16777216) as tx_hash,
    tx_position::number(38,0) as tx_position,
    trace_index::number(19,0) as trace_index,
    from_address::varchar(16777216) as from_address,
    to_address::varchar(16777216) as to_address,
    input::varchar(16777216) as input,
    output::varchar(16777216) as output,
    type::varchar(16777216) as type,
    trace_address::varchar(16777216) as trace_address,
    sub_traces::number(18,0) as sub_traces,
    value::float as value,
    value_precise_raw::varchar(16777216) as value_precise_raw,  -- VARCHAR: String representation preserving exact precision
    value_precise::varchar(16777216) as value_precise,  -- VARCHAR: String representation for human readability
    value_hex::varchar(16777216) as value_hex,
    gas::number(38,0) as gas,
    gas_used::number(38,0) as gas_used,
    origin_from_address::varchar(16777216) as origin_from_address,
    origin_to_address::varchar(16777216) as origin_to_address,
    origin_function_signature::varchar(16777216) as origin_function_signature,
    trace_succeeded::boolean as trace_succeeded,
    error_reason::varchar(16777216) as error_reason,
    revert_reason::varchar(16777216) as revert_reason,
    tx_succeeded::boolean as tx_succeeded,
    fact_traces_id::varchar(32) as fact_traces_id
from {{ source("ETHEREUM_FLIPSIDE", "fact_traces") }}
{% if not is_incremental() %}

where 1=1

{% else %}

where {{ build_date_cte_filter(
    date_column='block_timestamp',
    lookback_days=lookback_days
) }}

{% endif %}
  and {{ test_mode_filter() }}

