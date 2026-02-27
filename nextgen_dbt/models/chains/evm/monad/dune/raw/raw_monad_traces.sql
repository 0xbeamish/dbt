{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_traces",
    materialized="incremental",
    unique_key=["TX_HASH_HEX", "TRACE_ADDRESS"],
    incremental_strategy="merge",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'BLOCK_DATE')],
    merge_exclude_columns=["TX_HASH_HEX", "TRACE_ADDRESS", "ingested_at"],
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


-- Column order matches Dune traces table
-- Explicit type casting to enforce schema contract from Dune
-- Note: Type casting is for type safety, NOT data transformation (no LOWER(), no value conversions, etc.)
-- Note: trace_index will be computed in Bronze using TRACE_ADDRESS
select
    BLOCK_TIME::timestamp_ntz as BLOCK_TIME,
    BLOCK_NUMBER::number(38,0) as BLOCK_NUMBER,
    -- FIX P2-3: Add overflow guard matching Sei pattern. Failed traces can have uint256 max values
    -- (1.16e77) which overflow NUMBER(38,0). NULL these out — they represent attempted transfers
    -- in failed traces, not actual value movement.
    CASE
        WHEN VALUE > 1e38 THEN NULL
        ELSE VALUE::number(38,0)
    END as VALUE,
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
    -- FIX P3-4: Upstream is NUMBER(19,0) — match precision to avoid narrowing
    SUB_TRACES::number(19,0) as SUB_TRACES,
    ERROR::varchar(16777216) as ERROR,
    TX_SUCCESS::boolean as TX_SUCCESS,
    TX_HASH::varchar(16777216) as TX_HASH,
    TX_HASH_HEX::varchar(16777216) as TX_HASH_HEX,
    "FROM"::varchar(16777216) as "FROM",
    FROM_HEX::varchar(16777216) as FROM_HEX,
    "TO"::varchar(16777216) as "TO",
    TO_HEX::varchar(16777216) as TO_HEX,
    -- FIX P3-3: Monad upstream is ARRAY(NUMBER(19,0)) (typed array, same as Sei).
    -- Use ::VARIANT::varchar for typed arrays to match Sei pattern. Direct ::varchar fails on typed arrays.
    TRACE_ADDRESS::VARIANT::varchar(16777216) as TRACE_ADDRESS,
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
    BLOCK_DATE::date as BLOCK_DATE,
    -- Audit timestamps (matches Bronze/Silver/Gold pattern)
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at
from {{ source("MONAD_DUNE", "traces") }}
where {{ build_date_cte_filter(
    date_column='BLOCK_DATE',
    lookback_days=lookback_days
) }}
-- Returns date filter on incremental, 1=1 on --full-refresh (when lookback_days is none)
