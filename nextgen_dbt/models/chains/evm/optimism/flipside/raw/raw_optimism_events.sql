{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_events",
    materialized="incremental",
    unique_key=["tx_hash", "event_index"],
    incremental_strategy="merge",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_timestamp')],
    merge_exclude_columns=["tx_hash", "event_index", "ingested_at"],
    snowflake_warehouse='NEXTGEN_OPTIMISM_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_OPTIMISM_SMALL', 'NEXTGEN_OPTIMISM_XL')],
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

-- Column order matches Flipside fact_event_logs schema exactly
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
    fact_event_logs_id::varchar(32) as fact_event_logs_id,
    -- Flipside audit timestamps (from source)
    inserted_timestamp::timestamp_ntz(9) as inserted_timestamp,
    modified_timestamp::timestamp_ntz(9) as modified_timestamp,
    -- Audit timestamps (matches Bronze/Silver/Gold pattern)
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at
from {{ source("OPTIMISM_FLIPSIDE", "fact_event_logs") }}
where {{ build_date_cte_filter(
    date_column='block_timestamp',
    lookback_days=lookback_days
) }}
-- Returns date filter on incremental, 1=1 on --full-refresh (when lookback_days is none)
