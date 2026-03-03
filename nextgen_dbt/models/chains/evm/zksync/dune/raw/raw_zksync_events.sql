{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_events",
    materialized="incremental",
    unique_key=["TX_HASH_HEX", "INDEX"],
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'BLOCK_DATE')
    ],
    merge_exclude_columns=["TX_HASH_HEX", "INDEX", "ingested_at"],
    snowflake_warehouse='NEXTGEN_ZKSYNC_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_ZKSYNC_SMALL', 'NEXTGEN_ZKSYNC_XL')],
    database="RAW",
    schema="ZKSYNC",
    group="zksync"
) }}

-- RAW layer: Incremental table over Dune source with explicit type enforcement
-- Explicitly list columns to prevent schema drift and force errors on upstream changes
-- Incremental: Uses get_lookback_days() for consistent date filtering
-- Dev runs: Use --vars '{"test_mode": true}' for 1-day window + small warehouse
-- Custom: Use --vars '{"lookback_days": 7}' to override window size
-- NOTE: ZkSync logs have 27 cols vs Kaia's 25 — extra L1_BATCH_NUMBER, L1_BATCH_TX_INDEX


-- Column order matches Dune logs table
-- Explicit type casting to enforce schema contract from Dune
-- Note: Type casting is for type safety, NOT data transformation (no LOWER(), no CONVERT_TIMEZONE(), etc.)
-- DUNE SIMPLIFICATION: Dune provides BLOCK_DATE, TX_FROM_HEX, and TX_TO_HEX in logs!
select
    BLOCK_TIME::timestamp_ntz as BLOCK_TIME,
    BLOCK_NUMBER::number(38,0) as BLOCK_NUMBER,
    BLOCK_HASH::varchar(16777216) as BLOCK_HASH,  -- BINARY kept alongside _HEX; only _HEX used downstream
    BLOCK_HASH_HEX::varchar(16777216) as BLOCK_HASH_HEX,
    CONTRACT_ADDRESS::varchar(16777216) as CONTRACT_ADDRESS,  -- BINARY kept alongside _HEX; only _HEX used downstream
    CONTRACT_ADDRESS_HEX::varchar(16777216) as CONTRACT_ADDRESS_HEX,
    TOPIC0::varchar(16777216) as TOPIC0,  -- BINARY kept alongside _HEX; only _HEX used downstream
    TOPIC0_HEX::varchar(16777216) as TOPIC0_HEX,
    TOPIC1::varchar(16777216) as TOPIC1,  -- BINARY kept alongside _HEX; only _HEX used downstream
    TOPIC1_HEX::varchar(16777216) as TOPIC1_HEX,
    TOPIC2::varchar(16777216) as TOPIC2,  -- BINARY kept alongside _HEX; only _HEX used downstream
    TOPIC2_HEX::varchar(16777216) as TOPIC2_HEX,
    TOPIC3::varchar(16777216) as TOPIC3,  -- BINARY kept alongside _HEX; only _HEX used downstream
    TOPIC3_HEX::varchar(16777216) as TOPIC3_HEX,
    DATA::varchar(16777216) as DATA,  -- BINARY kept alongside _HEX; only _HEX used downstream
    DATA_HEX::varchar(16777216) as DATA_HEX,
    TX_HASH::varchar(16777216) as TX_HASH,  -- BINARY kept alongside _HEX; only _HEX used downstream
    TX_HASH_HEX::varchar(16777216) as TX_HASH_HEX,
    INDEX::number(38,0) as INDEX,
    TX_INDEX::number(38,0) as TX_INDEX,
    BLOCK_DATE::date as BLOCK_DATE,
    TX_FROM::varchar(16777216) as TX_FROM,  -- BINARY kept alongside _HEX; only _HEX used downstream
    TX_FROM_HEX::varchar(16777216) as TX_FROM_HEX,
    TX_TO::varchar(16777216) as TX_TO,  -- BINARY kept alongside _HEX; only _HEX used downstream
    TX_TO_HEX::varchar(16777216) as TX_TO_HEX,
    -- ZkSync-specific: L2 rollup batch metadata (not in Kaia)
    L1_BATCH_NUMBER::number(19,0) as L1_BATCH_NUMBER,
    L1_BATCH_TX_INDEX::number(19,0) as L1_BATCH_TX_INDEX,
    -- Audit timestamps: Dune has no INSERTED/MODIFIED_TIMESTAMP; we generate our own for lineage tracking
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at
from {{ source("ZKSYNC_DUNE", "logs") }}
where {{ build_date_cte_filter(
    date_column='BLOCK_DATE',
    lookback_days=lookback_days
) }}
-- Returns date filter on incremental, 1=1 on --full-refresh (when lookback_days is none)
