{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_traces",
    materialized="incremental",
    unique_key=["tx_hash", "trace_index"],
    incremental_strategy="merge",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_timestamp')],
    merge_exclude_columns=["tx_hash", "trace_index", "ingested_at"],
    snowflake_warehouse='NEXTGEN_OPTIMISM_MEDIUM',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_OPTIMISM_MEDIUM', 'NEXTGEN_OPTIMISM_2XL')],
    full_refresh=var("allow_full_refresh_chains", false),
    database="RAW",
    schema="OPTIMISM",
    group="optimism"
) }}

-- RAW layer: Incremental table over Flipside source with explicit type enforcement
-- Explicitly list columns to prevent schema drift and force errors on upstream changes
-- Incremental: Uses get_lookback_days() for consistent date filtering
-- Dev runs: Use --vars '{"test_mode": true}' for 1-day window + small warehouse
-- Custom: Use --vars '{"lookback_days": 7}' to override window size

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
    value_precise_raw::varchar(16777216) as value_precise_raw,
    value_precise::varchar(16777216) as value_precise,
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
    fact_traces_id::varchar(32) as fact_traces_id,
    -- Flipside audit timestamps (from source)
    inserted_timestamp::timestamp_ntz(9) as inserted_timestamp,
    modified_timestamp::timestamp_ntz(9) as modified_timestamp,
    -- Audit timestamps (matches Bronze/Silver/Gold pattern)
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at
from {{ source("OPTIMISM_FLIPSIDE", "fact_traces") }}
where {{ build_date_cte_filter(
    date_column='block_timestamp',
    lookback_days=lookback_days
) }}
-- Returns date filter on incremental, 1=1 on --full-refresh (when lookback_days is none)
