{% set lookback_days = var('lookback_days', 3) %}

{{ config(
    alias="fact_events",
    materialized="incremental",
    unique_key=["TX_HASH_HEX", "INDEX"],
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'BLOCK_DATE')
    ],
    snowflake_warehouse='NEXTGEN_KAIA_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_KAIA_SMALL', 'NEXTGEN_KAIA_XL')],
    database="RAW",
    schema="KAIA"
) }}

-- RAW layer: Incremental table over Dune source with explicit type enforcement
-- Explicitly list columns to prevent schema drift and force errors on upstream changes
-- Incremental: 5-day lookback to ensure data availability
-- Test mode: Use --vars '{"test_mode": true}' to limit data to trailing 14 days
--            Or override with --vars '{"test_mode": true, "test_start_date": "2024-01-01", "test_end_date": "2024-01-02"}'


-- Column order matches Dune logs table
-- Explicit type casting to enforce schema contract from Dune
-- Note: Type casting is for type safety, NOT data transformation (no LOWER(), no CONVERT_TIMEZONE(), etc.)
-- DUNE SIMPLIFICATION: Dune provides BLOCK_DATE, TX_FROM_HEX, and TX_TO_HEX in logs!
select
    BLOCK_TIME::timestamp_ntz as BLOCK_TIME,
    BLOCK_NUMBER::number(38,0) as BLOCK_NUMBER,
    BLOCK_HASH::varchar(16777216) as BLOCK_HASH,
    BLOCK_HASH_HEX::varchar(16777216) as BLOCK_HASH_HEX,
    CONTRACT_ADDRESS::varchar(16777216) as CONTRACT_ADDRESS,
    CONTRACT_ADDRESS_HEX::varchar(16777216) as CONTRACT_ADDRESS_HEX,
    TOPIC0::varchar(16777216) as TOPIC0,
    TOPIC0_HEX::varchar(16777216) as TOPIC0_HEX,
    TOPIC1::varchar(16777216) as TOPIC1,
    TOPIC1_HEX::varchar(16777216) as TOPIC1_HEX,
    TOPIC2::varchar(16777216) as TOPIC2,
    TOPIC2_HEX::varchar(16777216) as TOPIC2_HEX,
    TOPIC3::varchar(16777216) as TOPIC3,
    TOPIC3_HEX::varchar(16777216) as TOPIC3_HEX,
    DATA::varchar(16777216) as DATA,
    DATA_HEX::varchar(16777216) as DATA_HEX,
    TX_HASH::varchar(16777216) as TX_HASH,
    TX_HASH_HEX::varchar(16777216) as TX_HASH_HEX,
    INDEX::number(38,0) as INDEX,
    TX_INDEX::number(38,0) as TX_INDEX,
    BLOCK_DATE::date as BLOCK_DATE,  -- ✅ Dune provides this (will be mapped in Bronze)
    TX_FROM::varchar(16777216) as TX_FROM,  -- ✅ Dune provides this (will be mapped in Bronze)
    TX_FROM_HEX::varchar(16777216) as TX_FROM_HEX,  -- ✅ Dune provides this (will be mapped in Bronze)
    TX_TO::varchar(16777216) as TX_TO,  -- ✅ Dune provides this (will be mapped in Bronze)
    TX_TO_HEX::varchar(16777216) as TX_TO_HEX  -- ✅ Dune provides this (will be mapped in Bronze)
from {{ source("KAIA_DUNE", "logs") }}
{% if not is_incremental() %}

where 1=1

{% else %}

where {{ build_date_cte_filter(
    date_column='BLOCK_DATE',
    lookback_days=lookback_days
) }}

{% endif %}
  and {{ test_mode_filter(timestamp_column='BLOCK_DATE') }}
