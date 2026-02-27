{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_transactions",
    materialized="incremental",
    unique_key=["hash_hex"],
    incremental_strategy="merge",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    merge_exclude_columns=["hash_hex", "ingested_at"],
    snowflake_warehouse='NEXTGEN_MONAD_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_MONAD_SMALL', 'NEXTGEN_MONAD_XL')],
    full_refresh=var("allow_full_refresh_chains", false),
    database="RAW",
    schema="MONAD",
    group="monad"
) }}

-- RAW layer: Incremental table over Dune source with explicit type enforcement
-- Explicitly list columns to prevent schema drift and force errors on upstream changes
-- Incremental: Uses get_lookback_days() for consistent date filtering
-- Dev runs: Use --vars '{"test_mode": true}' for 1-day window + small warehouse
-- Custom: Use --vars '{"lookback_days": 7}' to override window size
--
-- RAW layer rules:
-- - No renames: Keep original field names from source
-- - Type casting only: No LOWER(), no value conversions, no coalesce
-- - Preserve nulls: Don't coalesce to 0 or default values


-- Column order matches Dune zksync_dune.monad.transactions schema exactly
-- Explicit type casting to enforce schema contract from Dune
select
    block_time::timestamp_ntz as block_time,
    block_number::number(38,0) as block_number,
    value::varchar(16777216) as value,  -- Dune FLOAT can lose precision on large wei values, keep as string
    value_binary::varchar(16777216) as value_binary,
    gas_limit::number(38,0) as gas_limit,
    gas_price::varchar(16777216) as gas_price,  -- Dune FLOAT, keep as string to preserve precision
    gas_price_binary::varchar(16777216) as gas_price_binary,
    gas_used::number(38,0) as gas_used,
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
    -- Dune includes L1 settlement columns in its common schema for all chains.
    -- For Monad (L1), these are always NULL. Kept for source completeness.
    l1_gas_used::number(38,0) as l1_gas_used,
    l1_gas_price::number(38,0) as l1_gas_price,
    l1_fee::number(38,0) as l1_fee,
    l1_fee_scalar::float as l1_fee_scalar,
    l1_block_number::number(38,0) as l1_block_number,
    l1_timestamp::number(38,0) as l1_timestamp,
    l1_tx_origin::varchar(16777216) as l1_tx_origin,
    l1_tx_origin_hex::varchar(16777216) as l1_tx_origin_hex,
    -- EIP-7702 authorization list
    authorization_list::variant as authorization_list,
    -- Audit timestamps (matches Bronze/Silver/Gold pattern)
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at
from {{ source("MONAD_DUNE", "transactions") }}
where {{ build_date_cte_filter(
    date_column='block_date',
    lookback_days=lookback_days
) }}
-- Returns date filter on incremental, 1=1 on --full-refresh (when lookback_days is none)
