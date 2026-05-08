{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_transactions",
    materialized="incremental",
    unique_key="block_date",
    incremental_strategy="delete+insert",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    snowflake_warehouse='NEXTGEN_MANTLE_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_MANTLE_SMALL', 'NEXTGEN_MANTLE_XL')],
    full_refresh=var("allow_full_refresh_chains", false),
    database="RAW",
    schema="MANTLE",
    group="mantle"
) }}

-- RAW layer: Incremental table over Dune source with explicit type enforcement
-- Explicitly list columns to prevent schema drift and force errors on upstream changes
--
-- MANTLE-SPECIFIC (OP-Stack L2):
--   - Passes through L1_FEE, L1_GAS_USED, L1_GAS_PRICE, L1_FEE_SCALAR,
--     L1_BLOCK_NUMBER, L1_TIMESTAMP, L1_TX_ORIGIN_HEX for L1 settlement fee accounting.
--   - VALUE_BINARY / GAS_PRICE_BINARY are the precision source of truth — Bronze converts
--     to NUMBER(38,0) via hex→numeric (no FLOAT shortcut). Dune's FLOAT `value` / `gas_price`
--     columns are kept for provenance but NOT used in derivations.
--   - CHAIN_ID is NULL on ~46% of recent transactions (Mantle system txns, type='126',
--     from 0xdeaddead...0001). Do NOT use CHAIN_ID as a required key; chain is always
--     literal 'mantle' downstream.
select
    block_time::timestamp_ltz as block_time,
    block_number::number(38,0) as block_number,
    value::varchar(16777216) as value,  -- Dune FLOAT; kept for provenance, NOT used by Bronze (see VALUE_BINARY)
    value_binary::varchar(16777216) as value_binary,
    gas_limit::number(38,0) as gas_limit,
    gas_price::varchar(16777216) as gas_price,  -- Dune FLOAT; kept for provenance, NOT used (see GAS_PRICE_BINARY)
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
    -- OP-Stack L1 settlement fields (Mantle-specific, not present on Kaia)
    l1_gas_used::number(38,0) as l1_gas_used,
    l1_gas_price::number(38,0) as l1_gas_price,
    l1_fee::number(38,0) as l1_fee,
    l1_fee_scalar::float as l1_fee_scalar,
    l1_block_number::number(38,0) as l1_block_number,
    l1_timestamp::number(38,0) as l1_timestamp,
    l1_tx_origin::varchar(16777216) as l1_tx_origin,
    l1_tx_origin_hex::varchar(16777216) as l1_tx_origin_hex,
    -- Audit timestamps (matches Bronze/Silver/Gold pattern)
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at
from {{ source("MANTLE_DUNE", "transactions") }}
where {{ build_date_cte_filter(
    date_column='block_date',
    lookback_days=lookback_days
) }}
-- Returns date filter on incremental, 1=1 on --full-refresh (when lookback_days is none)
