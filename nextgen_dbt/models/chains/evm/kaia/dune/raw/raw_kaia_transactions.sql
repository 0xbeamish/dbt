{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_transactions",
    materialized="incremental",
    unique_key=["HASH_HEX"],
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'BLOCK_DATE')
    ],
    merge_exclude_columns=["HASH_HEX", "ingested_at"],
    snowflake_warehouse='NEXTGEN_KAIA_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_KAIA_SMALL', 'NEXTGEN_KAIA_XL')],
    database="RAW",
    schema="KAIA"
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
    BLOCK_TIME::timestamp_ntz as BLOCK_TIME,
    BLOCK_NUMBER::number(38,0) as BLOCK_NUMBER,
    VALUE::varchar(16777216) as VALUE,  -- Dune provides in scientific notation (e.g., 1.5e+20), keep AS-IS in RAW
    VALUE_BINARY::varchar(16777216) as VALUE_BINARY,
    GAS_LIMIT::number(38,0) as GAS_LIMIT,
    GAS_PRICE::number(38,0) as GAS_PRICE,  -- CSV shows numeric (25000000000), cast directly
    GAS_PRICE_BINARY::varchar(16777216) as GAS_PRICE_BINARY,
    GAS_USED::number(38,0) as GAS_USED,
    FEE_PAYER::varchar(16777216) as FEE_PAYER,
    FEE_PAYER_HEX::varchar(16777216) as FEE_PAYER_HEX,
    MAX_FEE_PER_GAS::number(38,0) as MAX_FEE_PER_GAS,  -- CSV shows empty, but cast to number for consistency
    MAX_PRIORITY_FEE_PER_GAS::number(38,0) as MAX_PRIORITY_FEE_PER_GAS,  -- CSV shows empty, but cast to number for consistency
    PRIORITY_FEE_PER_GAS::number(38,0) as PRIORITY_FEE_PER_GAS,
    NONCE::number(38,0) as NONCE,  -- Dune provides as numeric (unlike blocks which are hex)
    INDEX::number(38,0) as INDEX,
    SUCCESS::boolean as SUCCESS,
    "FROM"::varchar(16777216) as "FROM",
    FROM_HEX::varchar(16777216) as FROM_HEX,
    "TO"::varchar(16777216) as "TO",
    TO_HEX::varchar(16777216) as TO_HEX,
    BLOCK_HASH::varchar(16777216) as BLOCK_HASH,
    BLOCK_HASH_HEX::varchar(16777216) as BLOCK_HASH_HEX,
    DATA::varchar(16777216) as DATA,
    DATA_HEX::varchar(16777216) as DATA_HEX,
    HASH::varchar(16777216) as HASH,
    HASH_HEX::varchar(16777216) as HASH_HEX,
    TYPE::varchar(16777216) as TYPE,
    ACCESS_LIST::variant as ACCESS_LIST,
    CHAIN_ID::varchar(16777216) as CHAIN_ID,  -- Dune stores as hex string (e.g., '0x2019'), keep AS-IS in RAW
    BLOCK_DATE::date as BLOCK_DATE,
    -- Audit timestamps (matches Bronze/Silver/Gold pattern)
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at
from {{ source("KAIA_DUNE", "transactions") }}
where {{ build_date_cte_filter(
    date_column='BLOCK_DATE',
    lookback_days=lookback_days
) }}
-- Returns date filter on incremental, 1=1 on --full-refresh (when lookback_days is none)
