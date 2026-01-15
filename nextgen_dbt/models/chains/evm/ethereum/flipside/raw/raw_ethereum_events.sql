{% set lookback_days = var('lookback_days', 3) %}

{{ config(
    alias="fact_events",
    materialized="incremental",
    unique_key=["tx_hash", "event_index"],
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
-- Test mode: Use --vars '{"test_mode": true}' to limit data to trailing 14 days
--            Or override with --vars '{"test_mode": true, "test_start_date": "2024-01-01", "test_end_date": "2024-01-02"}'


-- Column order matches Flipside fact_event_logs CSV exactly (from flipside_event_logs.csv)
-- Explicit type casting to enforce schema contract from Flipside
select
    block_number::number(38,0) as block_number,
    block_timestamp::timestamp_ntz(9) as block_timestamp,
    tx_hash::varchar(16777216) as tx_hash,
    tx_position::number(38,0) as tx_position,
    event_index::number(38,0) as event_index,
    contract_address::varchar(16777216) as contract_address,
    topics::variant as topics,
    topic_0::varchar(16777216) as topic_0,
    topic_1::varchar(16777216) as topic_1,
    topic_2::varchar(16777216) as topic_2,
    topic_3::varchar(16777216) as topic_3,
    data::varchar(16777216) as data,
    event_removed::boolean as event_removed,
    origin_from_address::varchar(16777216) as origin_from_address,
    origin_to_address::varchar(16777216) as origin_to_address,
    origin_function_signature::varchar(16777216) as origin_function_signature,
    tx_succeeded::boolean as tx_succeeded,
    fact_event_logs_id::varchar(32) as fact_event_logs_id
from {{ source("ETHEREUM_FLIPSIDE", "fact_event_logs") }}
{% if not is_incremental() %}

where 1=1

{% else %}

where {{ build_date_cte_filter(
    date_column='block_timestamp',
    lookback_days=lookback_days
) }}

{% endif %}
  and {{ test_mode_filter() }}

