{% set lookback_days = var('lookback_days', 3) %}

{{ config(
    alias="fact_traces",
    materialized="incremental",
    unique_key=["TX_HASH_HEX", "TRACE_ADDRESS"],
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


-- Column order matches Dune traces table
-- Explicit type casting to enforce schema contract from Dune
-- Note: Type casting is for type safety, NOT data transformation (no LOWER(), no value conversions, etc.)
-- Note: trace_index will be computed in Bronze using TRACE_ADDRESS
select
    BLOCK_TIME::timestamp_ntz as BLOCK_TIME,
    BLOCK_NUMBER::number(38,0) as BLOCK_NUMBER,
    VALUE::number(38,0) as VALUE,
    VALUE_BINARY::varchar(16777216) as VALUE_BINARY,
    GAS::number(38,0) as GAS,
    GAS_USED::number(38,0) as GAS_USED,
    BLOCK_HASH::varchar(16777216) as BLOCK_HASH,
    BLOCK_HASH_HEX::varchar(16777216) as BLOCK_HASH_HEX,
    SUCCESS::boolean as SUCCESS,
    TX_INDEX::number(38,0) as TX_INDEX,
    TX_FROM::varchar(16777216) as TX_FROM,
    TX_FROM_HEX::varchar(16777216) as TX_FROM_HEX,
    TX_TO::varchar(16777216) as TX_TO,
    TX_TO_HEX::varchar(16777216) as TX_TO_HEX,
    SUB_TRACES::number(18,0) as SUB_TRACES,
    ERROR::varchar(16777216) as ERROR,
    TX_SUCCESS::boolean as TX_SUCCESS,
    TX_HASH::varchar(16777216) as TX_HASH,
    TX_HASH_HEX::varchar(16777216) as TX_HASH_HEX,
    "FROM"::varchar(16777216) as "FROM",
    FROM_HEX::varchar(16777216) as FROM_HEX,
    "TO"::varchar(16777216) as "TO",
    TO_HEX::varchar(16777216) as TO_HEX,
    TRACE_ADDRESS::varchar(16777216) as TRACE_ADDRESS,
    TYPE::varchar(16777216) as TYPE,
    ADDRESS::varchar(16777216) as ADDRESS,
    ADDRESS_HEX::varchar(16777216) as ADDRESS_HEX,
    CODE::varchar(16777216) as CODE,
    CODE_HEX::varchar(16777216) as CODE_HEX,
    CALL_TYPE::varchar(16777216) as CALL_TYPE,
    INPUT::varchar(16777216) as INPUT,
    INPUT_HEX::varchar(16777216) as INPUT_HEX,
    OUTPUT::varchar(16777216) as OUTPUT,
    OUTPUT_HEX::varchar(16777216) as OUTPUT_HEX,
    REFUND_ADDRESS::varchar(16777216) as REFUND_ADDRESS,
    REFUND_ADDRESS_HEX::varchar(16777216) as REFUND_ADDRESS_HEX,
    REVERT_REASON::varchar(16777216) as REVERT_REASON,
    BLOCK_DATE::date as BLOCK_DATE
from {{ source("KAIA_DUNE", "traces") }}
{% if not is_incremental() %}

where 1=1

{% else %}

where {{ build_date_cte_filter(
    date_column='BLOCK_DATE',
    lookback_days=lookback_days
) }}

{% endif %}
  and {{ test_mode_filter(timestamp_column='BLOCK_DATE') }}
