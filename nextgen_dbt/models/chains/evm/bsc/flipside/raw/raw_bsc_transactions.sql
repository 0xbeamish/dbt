{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_transactions",
    materialized="incremental",
    unique_key=["tx_hash"],
    incremental_strategy="merge",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_timestamp')],
    merge_exclude_columns=["tx_hash", "ingested_at"],
    snowflake_warehouse='NEXTGEN_BSC_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_BSC_SMALL', 'NEXTGEN_BSC_XL')],
    full_refresh=var("allow_full_refresh_chains", false),
    database="RAW",
    schema="BSC",
    group="bsc"
) }}

-- RAW layer: Incremental table over Flipside source with explicit type enforcement
-- Explicitly list columns to prevent schema drift and force errors on upstream changes
-- Incremental: Uses get_lookback_days() for consistent date filtering
-- Dev runs: Use --vars '{"test_mode": true}' for 1-day window + small warehouse
-- Custom: Use --vars '{"lookback_days": 7}' to override window size


-- Column order matches Flipside BSC_FLIPSIDE.CORE.FACT_TRANSACTIONS schema exactly
-- Explicit type casting to enforce schema contract from Flipside
-- RAW layer: 1:1 copy of source - no NULL padding or column additions
select
    block_number::number(38,0) as block_number,
    block_timestamp::timestamp_ntz(9) as block_timestamp,
    tx_hash::varchar(16777216) as tx_hash,
    from_address::varchar(16777216) as from_address,
    to_address::varchar(16777216) as to_address,
    origin_function_signature::varchar(16777216) as origin_function_signature,
    value::float as value,
    value_precise_raw::varchar(16777216) as value_precise_raw,
    value_precise::varchar(16777216) as value_precise,
    tx_fee::float as tx_fee,
    tx_fee_precise::varchar(16777216) as tx_fee_precise,
    tx_succeeded::boolean as tx_succeeded,
    tx_type::number(38,0) as tx_type,
    nonce::number(38,0) as nonce,
    tx_position::number(38,0) as tx_position,
    input_data::varchar(16777216) as input_data,
    gas_price::float as gas_price,
    effective_gas_price::float as effective_gas_price,
    gas_used::number(38,0) as gas_used,
    gas_limit::number(38,0) as gas_limit,
    cumulative_gas_used::number(38,0) as cumulative_gas_used,
    max_fee_per_gas::float as max_fee_per_gas,
    max_priority_fee_per_gas::float as max_priority_fee_per_gas,
    blob_versioned_hashes::variant as blob_versioned_hashes,
    max_fee_per_blob_gas::float as max_fee_per_blob_gas,
    blob_gas_used::varchar(16777216) as blob_gas_used,
    blob_gas_price::float as blob_gas_price,
    y_parity::number(38,0) as y_parity,
    access_list::variant as access_list,
    r::varchar(16777216) as r,
    s::varchar(16777216) as s,
    v::number(38,0) as v,
    fact_transactions_id::varchar(32) as fact_transactions_id,
    -- Audit timestamps (matches Bronze/Silver/Gold pattern)
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at
from {{ source("BSC_FLIPSIDE", "fact_transactions") }}
where {{ build_date_cte_filter(
    date_column='block_timestamp',
    lookback_days=lookback_days
) }}
-- Returns date filter on incremental, 1=1 on --full-refresh (when lookback_days is none)
