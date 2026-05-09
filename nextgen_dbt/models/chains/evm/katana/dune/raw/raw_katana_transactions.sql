{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_transactions",
    materialized="incremental",
    unique_key="block_date",
    incremental_strategy="delete+insert",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    snowflake_warehouse='NEXTGEN_KATANA_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_KATANA_SMALL', 'NEXTGEN_KATANA_XL')],
    full_refresh=var("allow_full_refresh_chains", false),
    database="RAW",
    schema="KATANA",
    group="katana"
) }}

-- RAW layer: Incremental table over Dune source with explicit type enforcement
-- Explicitly list columns to prevent schema drift and force errors on upstream changes.
-- Schema contract verified against ZKSYNC_DUNE.KATANA.TRANSACTIONS information_schema.
-- Notable katana-specific columns vs canonical EVM-via-Dune pattern (e.g. kaia):
--   * No FEE_PAYER / FEE_PAYER_HEX (those are kaia/Klaytn-specific)
--   * GAS_PRICE arrives as FLOAT (cast via float→number to avoid hard precision loss)
--   * OP-Stack-style L1 settlement fields (L1_GAS_USED, L1_FEE, etc.)
--   * ZK-stack L1 batch metadata (L1_BATCH_NUMBER, L1_BATCH_TX_INDEX)
--   * EIP-7702 AUTHORIZATION_LIST
-- Type casting is for type safety, NOT data transformation (no LOWER(), no value conversions).
select
    block_time::timestamp_ntz as block_time,
    block_number::number(38,0) as block_number,
    value::varchar(16777216) as value,  -- Dune provides in scientific notation; keep AS-IS in RAW
    value_binary::varchar(16777216) as value_binary,
    gas_limit::number(38,0) as gas_limit,
    gas_price::float::number(38,0) as gas_price,  -- Dune ships FLOAT for katana; widen via FLOAT→NUMBER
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
    -- OP-Stack L1 settlement metadata
    l1_gas_used::number(38,0) as l1_gas_used,
    l1_gas_price::number(38,0) as l1_gas_price,
    l1_fee::number(38,0) as l1_fee,
    l1_fee_scalar::float as l1_fee_scalar,
    l1_block_number::number(38,0) as l1_block_number,
    l1_timestamp::number(38,0) as l1_timestamp,
    l1_tx_origin::varchar(16777216) as l1_tx_origin,
    l1_tx_origin_hex::varchar(16777216) as l1_tx_origin_hex,
    -- ZK-stack L1 batch metadata
    l1_batch_number::number(38,0) as l1_batch_number,
    l1_batch_tx_index::number(38,0) as l1_batch_tx_index,
    -- Operator fee parameters (Isthmus / OP-Stack post-fork)
    operator_fee_constant::number(38,0) as operator_fee_constant,
    operator_fee_scalar::number(38,0) as operator_fee_scalar,
    -- EIP-7702 (set code) authorizations
    authorization_list::variant as authorization_list,
    -- Audit timestamps (matches Bronze/Silver/Gold pattern)
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at
from {{ source("KATANA_DUNE", "transactions") }}
where {{ build_date_cte_filter(
    date_column='block_date',
    lookback_days=lookback_days
) }}
-- Returns date filter on incremental, 1=1 on --full-refresh (when lookback_days is none)
