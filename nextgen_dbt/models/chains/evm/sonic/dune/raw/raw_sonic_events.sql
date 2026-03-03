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


-- Column order matches Dune logs table
-- Explicit type casting to enforce schema contract from Dune
-- Note: Type casting is for type safety, NOT data transformation (no LOWER(), no CONVERT_TIMEZONE(), etc.)
-- DUNE SIMPLIFICATION: Dune provides BLOCK_DATE, TX_FROM_HEX, and TX_TO_HEX in logs!
select
    BLOCK_TIME::timestamp_ntz as BLOCK_TIME,
    BLOCK_NUMBER::number(38,0) as BLOCK_NUMBER,
    BLOCK_HASH::varchar(16777216) as BLOCK_HASH,  -- Dropped downstream; only _HEX variant used in Bronze+
    BLOCK_HASH_HEX::varchar(16777216) as BLOCK_HASH_HEX,
    CONTRACT_ADDRESS::varchar(16777216) as CONTRACT_ADDRESS,  -- Dropped downstream; only _HEX variant used in Bronze+
    CONTRACT_ADDRESS_HEX::varchar(16777216) as CONTRACT_ADDRESS_HEX,
    TOPIC0::varchar(16777216) as TOPIC0,  -- Dropped downstream; only _HEX variant used in Bronze+
    TOPIC0_HEX::varchar(16777216) as TOPIC0_HEX,
    TOPIC1::varchar(16777216) as TOPIC1,  -- Dropped downstream; only _HEX variant used in Bronze+
    TOPIC1_HEX::varchar(16777216) as TOPIC1_HEX,
    TOPIC2::varchar(16777216) as TOPIC2,  -- Dropped downstream; only _HEX variant used in Bronze+
    TOPIC2_HEX::varchar(16777216) as TOPIC2_HEX,
    TOPIC3::varchar(16777216) as TOPIC3,  -- Dropped downstream; only _HEX variant used in Bronze+
    TOPIC3_HEX::varchar(16777216) as TOPIC3_HEX,
    DATA::varchar(16777216) as DATA,  -- Dropped downstream; only _HEX variant used in Bronze+
    DATA_HEX::varchar(16777216) as DATA_HEX,
    TX_HASH::varchar(16777216) as TX_HASH,  -- Dropped downstream; only _HEX variant used in Bronze+
    TX_HASH_HEX::varchar(16777216) as TX_HASH_HEX,
    INDEX::number(38,0) as INDEX,
    TX_INDEX::number(38,0) as TX_INDEX,
    BLOCK_DATE::date as BLOCK_DATE,
    TX_FROM::varchar(16777216) as TX_FROM,  -- Dropped downstream; only _HEX variant used in Bronze+
    TX_FROM_HEX::varchar(16777216) as TX_FROM_HEX,
    TX_TO::varchar(16777216) as TX_TO,  -- Dropped downstream; only _HEX variant used in Bronze+
    TX_TO_HEX::varchar(16777216) as TX_TO_HEX,
    -- Audit timestamps: pipeline-controlled, not from source (dropped from source, regenerated each layer)
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at
from {{ source("SONIC_DUNE", "logs") }}
where {{ build_date_cte_filter(
    date_column='BLOCK_DATE',
    lookback_days=lookback_days
) }}
-- Returns date filter on incremental, 1=1 on --full-refresh (when lookback_days is none)
