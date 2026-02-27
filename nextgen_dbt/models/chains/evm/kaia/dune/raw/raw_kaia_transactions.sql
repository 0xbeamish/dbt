{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_transactions",
    materialized="incremental",
    unique_key=["hash_hex"],
    incremental_strategy="merge",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    merge_exclude_columns=["hash_hex", "ingested_at"],
    snowflake_warehouse='NEXTGEN_KAIA_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_KAIA_SMALL', 'NEXTGEN_KAIA_XL')],
    full_refresh=var("allow_full_refresh_chains", false),
    database="RAW",
    schema="KAIA",
    group="kaia"
) }}

-- RAW layer: Incremental table over Dune source with explicit type enforcement
-- Explicitly list columns to prevent schema drift and force errors on upstream changes
-- Incremental: Uses get_lookback_days() for consistent date filtering
-- Dev runs: Use --vars '{"test_mode": true}' for 1-day window + small warehouse
-- Custom: Use --vars '{"lookback_days": 7}' to override window size


-- Column order matches Dune transactions table
-- Explicit type casting to enforce schema contract from Dune
-- Note: Type casting is for type safety, NOT data transformation (no LOWER(), no value conversions, etc.)
select
    block_time::timestamp_ntz as block_time,
    block_number::number(38,0) as block_number,
    value::varchar(16777216) as value,  -- Dune provides in scientific notation (e.g., 1.5e+20), keep AS-IS in RAW
    value_binary::varchar(16777216) as value_binary,
    gas_limit::number(38,0) as gas_limit,
    gas_price::number(38,0) as gas_price,
    gas_price_binary::varchar(16777216) as gas_price_binary,
    gas_used::number(38,0) as gas_used,
    fee_payer::varchar(16777216) as fee_payer,
    fee_payer_hex::varchar(16777216) as fee_payer_hex,
    max_fee_per_gas::number(38,0) as max_fee_per_gas,
    max_priority_fee_per_gas::number(38,0) as max_priority_fee_per_gas,
    priority_fee_per_gas::number(38,0) as priority_fee_per_gas,
    nonce::number(38,0) as nonce,
    index::number(38,0) as index,
    success::boolean as success,
    "FROM"::varchar(16777216) as "from",  -- Reserved word, requires quoting
    from_hex::varchar(16777216) as from_hex,
    "TO"::varchar(16777216) as "to",  -- Reserved word, requires quoting
    to_hex::varchar(16777216) as to_hex,
    block_hash::varchar(16777216) as block_hash,
    block_hash_hex::varchar(16777216) as block_hash_hex,
    data::varchar(16777216) as data,
    data_hex::varchar(16777216) as data_hex,
    hash::varchar(16777216) as hash,
    hash_hex::varchar(16777216) as hash_hex,
    type::varchar(16777216) as type,
    access_list::variant as access_list,
    chain_id::varchar(16777216) as chain_id,
    block_date::date as block_date,
    -- Audit timestamps (matches Bronze/Silver/Gold pattern)
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at
from {{ source("KAIA_DUNE", "transactions") }}
where {{ build_date_cte_filter(
    date_column='block_date',
    lookback_days=lookback_days
) }}
-- Returns date filter on incremental, 1=1 on --full-refresh (when lookback_days is none)
