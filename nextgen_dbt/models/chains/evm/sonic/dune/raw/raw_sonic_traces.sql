{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_traces",
    materialized="incremental",
    unique_key=["TX_HASH_HEX", "TRACE_ADDRESS"],
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'BLOCK_DATE')
    ],
    merge_exclude_columns=["TX_HASH_HEX", "TRACE_ADDRESS", "ingested_at"],
    full_refresh=var("allow_full_refresh_chains", false),
    snowflake_warehouse='NEXTGEN_SONIC_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_SONIC_SMALL', 'NEXTGEN_SONIC_XL')],
    database="RAW",
    schema="SONIC",
    group="sonic"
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
    VALUE::float as VALUE,  -- Keep as float; uint256 max values overflow NUMBER(38,0)
    VALUE_BINARY::varchar(16777216) as VALUE_BINARY,
    GAS::number(38,0) as GAS,
    GAS_USED::number(38,0) as GAS_USED,
    BLOCK_HASH::varchar(16777216) as BLOCK_HASH,  -- Dropped downstream; only _HEX variant used in Bronze+
    BLOCK_HASH_HEX::varchar(16777216) as BLOCK_HASH_HEX,
    SUCCESS::boolean as SUCCESS,
    TX_INDEX::number(38,0) as TX_INDEX,
    TX_FROM::varchar(16777216) as TX_FROM,  -- Dropped downstream; only _HEX variant used in Bronze+
    TX_FROM_HEX::varchar(16777216) as TX_FROM_HEX,
    TX_TO::varchar(16777216) as TX_TO,  -- Dropped downstream; only _HEX variant used in Bronze+
    TX_TO_HEX::varchar(16777216) as TX_TO_HEX,
    -- FIX P3-4: Upstream is NUMBER(19,0) — match precision to avoid narrowing
    SUB_TRACES::number(19,0) as SUB_TRACES,
    ERROR::varchar(16777216) as ERROR,
    TX_SUCCESS::boolean as TX_SUCCESS,
    TX_HASH::varchar(16777216) as TX_HASH,  -- Dropped downstream; only _HEX variant used in Bronze+
    TX_HASH_HEX::varchar(16777216) as TX_HASH_HEX,
    "FROM"::varchar(16777216) as "FROM",  -- Dropped downstream; only _HEX variant used in Bronze+
    FROM_HEX::varchar(16777216) as FROM_HEX,
    "TO"::varchar(16777216) as "TO",  -- Dropped downstream; only _HEX variant used in Bronze+
    TO_HEX::varchar(16777216) as TO_HEX,
    TRACE_ADDRESS::varchar(16777216) as TRACE_ADDRESS,
    TYPE::varchar(16777216) as TYPE,
    ADDRESS::varchar(16777216) as ADDRESS,  -- Dropped downstream; only _HEX variant used in Bronze+
    ADDRESS_HEX::varchar(16777216) as ADDRESS_HEX,
    CODE::varchar(16777216) as CODE,  -- Dropped downstream; only _HEX variant used in Bronze+
    CODE_HEX::varchar(16777216) as CODE_HEX,
    CALL_TYPE::varchar(16777216) as CALL_TYPE,
    INPUT::varchar(16777216) as INPUT,  -- Dropped downstream; only _HEX variant used in Bronze+
    INPUT_HEX::varchar(16777216) as INPUT_HEX,
    OUTPUT::varchar(16777216) as OUTPUT,  -- Dropped downstream; only _HEX variant used in Bronze+
    OUTPUT_HEX::varchar(16777216) as OUTPUT_HEX,
    REFUND_ADDRESS::varchar(16777216) as REFUND_ADDRESS,  -- Dropped downstream; only _HEX variant used in Bronze+
    REFUND_ADDRESS_HEX::varchar(16777216) as REFUND_ADDRESS_HEX,
    REVERT_REASON::varchar(16777216) as REVERT_REASON,
    BLOCK_DATE::date as BLOCK_DATE,
    -- Audit timestamps: pipeline-controlled, not from source (dropped from source, regenerated each layer)
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at
from {{ source("SONIC_DUNE", "traces") }}
where {{ build_date_cte_filter(
    date_column='BLOCK_DATE',
    lookback_days=lookback_days
) }}
-- Returns date filter on incremental, 1=1 on --full-refresh (when lookback_days is none)
