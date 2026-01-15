{% set lookback_days = var('lookback_days', 3) %}

{{ config(
    alias="fact_transactions",
    materialized="incremental",
    unique_key=["tx_hash"],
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


-- Column order matches Flipside fact_transactions CSV exactly (from flipside_transactions.csv)
-- Explicit type casting to enforce schema contract from Flipside
select
    block_number::number(38,0) as block_number,
    block_timestamp::timestamp_ntz(9) as block_timestamp,
    tx_hash::varchar(16777216) as tx_hash,
    from_address::varchar(16777216) as from_address,
    to_address::varchar(16777216) as to_address,
    origin_function_signature::varchar(16777216) as origin_function_signature,
    value::float as value,
    value_precise_raw::varchar(16777216) as value_precise_raw,  -- VARCHAR: String representation preserving exact precision
    value_precise::varchar(16777216) as value_precise,  -- VARCHAR: String representation for human readability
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
    authorization_list::variant as authorization_list,
    r::varchar(16777216) as r,
    s::varchar(16777216) as s,
    v::number(38,0) as v,
    fact_transactions_id::varchar(32) as fact_transactions_id
from {{ source("ETHEREUM_FLIPSIDE", "fact_transactions") }}
{% if not is_incremental() %}

where 1=1

{% else %}

where {{ build_date_cte_filter(
    date_column='block_timestamp',
    lookback_days=lookback_days
) }}

{% endif %}
  and {{ test_mode_filter() }}

