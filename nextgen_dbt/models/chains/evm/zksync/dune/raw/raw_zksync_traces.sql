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
    snowflake_warehouse='NEXTGEN_ZKSYNC_MEDIUM',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_ZKSYNC_MEDIUM', 'NEXTGEN_ZKSYNC_2XL')],
    database="RAW",
    schema="ZKSYNC",
    group="zksync"
) }}

-- RAW layer: Incremental table over Dune source with explicit type enforcement
-- Explicitly list columns to prevent schema drift and force errors on upstream changes
-- Incremental: Uses get_lookback_days() for consistent date filtering
-- Dev runs: Use --vars '{"test_mode": true}' for 1-day window + small warehouse
-- Custom: Use --vars '{"lookback_days": 7}' to override window size
-- NOTE: ZkSync traces have 33 cols vs Kaia's 38 — missing TX_FROM/TX_FROM_HEX, TX_TO/TX_TO_HEX, REVERT_REASON
-- RAW is 1:1 with source: do NOT include columns that don't exist in source


-- Column order matches Dune traces table
-- Explicit type casting to enforce schema contract from Dune
-- Note: Type casting is for type safety, NOT data transformation (no LOWER(), no value conversions, etc.)
-- Note: trace_index will be computed in Bronze using TRACE_ADDRESS
select
    BLOCK_TIME::timestamp_ntz as BLOCK_TIME,
    BLOCK_NUMBER::number(38,0) as BLOCK_NUMBER,
    VALUE::float as VALUE,  -- Keep as float; uint256 max values (~1.16e77) overflow NUMBER(38,0)
    VALUE_BINARY::varchar(16777216) as VALUE_BINARY,  -- BINARY kept alongside _HEX; only _HEX used downstream
    GAS::number(38,0) as GAS,
    GAS_USED::number(38,0) as GAS_USED,
    BLOCK_HASH::varchar(16777216) as BLOCK_HASH,  -- BINARY kept alongside _HEX; only _HEX used downstream
    BLOCK_HASH_HEX::varchar(16777216) as BLOCK_HASH_HEX,
    SUCCESS::boolean as SUCCESS,
    TX_INDEX::number(38,0) as TX_INDEX,
    -- ZkSync traces do NOT have: TX_FROM, TX_FROM_HEX, TX_TO, TX_TO_HEX — NULL-padded in Bronze
    -- FIX P3-4: Upstream is NUMBER(19,0) -- match precision to avoid narrowing
    SUB_TRACES::number(19,0) as SUB_TRACES,
    ERROR::varchar(16777216) as ERROR,
    TX_SUCCESS::boolean as TX_SUCCESS,
    TX_HASH::varchar(16777216) as TX_HASH,  -- BINARY kept alongside _HEX; only _HEX used downstream
    TX_HASH_HEX::varchar(16777216) as TX_HASH_HEX,
    "FROM"::varchar(16777216) as "FROM",  -- BINARY kept alongside _HEX; only _HEX used downstream
    FROM_HEX::varchar(16777216) as FROM_HEX,
    "TO"::varchar(16777216) as "TO",  -- BINARY kept alongside _HEX; only _HEX used downstream
    TO_HEX::varchar(16777216) as TO_HEX,
    TRACE_ADDRESS::varchar(16777216) as TRACE_ADDRESS,
    TYPE::varchar(16777216) as TYPE,
    ADDRESS::varchar(16777216) as ADDRESS,  -- BINARY kept alongside _HEX; only _HEX used downstream
    ADDRESS_HEX::varchar(16777216) as ADDRESS_HEX,
    CODE::varchar(16777216) as CODE,  -- BINARY kept alongside _HEX; only _HEX used downstream
    CODE_HEX::varchar(16777216) as CODE_HEX,
    CALL_TYPE::varchar(16777216) as CALL_TYPE,
    INPUT::varchar(16777216) as INPUT,  -- BINARY kept alongside _HEX; only _HEX used downstream
    INPUT_HEX::varchar(16777216) as INPUT_HEX,
    OUTPUT::varchar(16777216) as OUTPUT,  -- BINARY kept alongside _HEX; only _HEX used downstream
    OUTPUT_HEX::varchar(16777216) as OUTPUT_HEX,
    REFUND_ADDRESS::varchar(16777216) as REFUND_ADDRESS,  -- BINARY kept alongside _HEX; only _HEX used downstream
    REFUND_ADDRESS_HEX::varchar(16777216) as REFUND_ADDRESS_HEX,
    -- ZkSync traces do NOT have: REVERT_REASON — NULL-padded in Bronze
    BLOCK_DATE::date as BLOCK_DATE,
    -- Audit timestamps: Dune has no INSERTED/MODIFIED_TIMESTAMP; we generate our own for lineage tracking
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at
from {{ source("ZKSYNC_DUNE", "traces") }}
where {{ build_date_cte_filter(
    date_column='BLOCK_DATE',
    lookback_days=lookback_days
) }}
-- Returns date filter on incremental, 1=1 on --full-refresh (when lookback_days is none)
