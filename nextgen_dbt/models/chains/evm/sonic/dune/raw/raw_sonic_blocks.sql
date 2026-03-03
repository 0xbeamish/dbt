{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_blocks",
    materialized="incremental",
    unique_key=["NUMBER"],
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'DATE')
    ],
    merge_exclude_columns=["NUMBER", "ingested_at"],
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
-- Sonic has 4 extra columns vs Kaia: BLOB_GAS_USED, EXCESS_BLOB_GAS, PARENT_BEACON_BLOCK_ROOT, PARENT_BEACON_BLOCK_ROOT_HEX


-- Column order matches Dune blocks table
-- Explicit type casting to enforce schema contract from Dune
-- Note: Type casting is for type safety, NOT data transformation (no LOWER(), no CONVERT_TIMEZONE(), etc.)
select
    TIME::timestamp_ntz as TIME,
    NUMBER::number(38,0) as NUMBER,
    GAS_LIMIT::number(38,0) as GAS_LIMIT,
    GAS_USED::number(38,0) as GAS_USED,
    DIFFICULTY::number(38,0) as DIFFICULTY,
    TOTAL_DIFFICULTY::number(38,0) as TOTAL_DIFFICULTY,
    SIZE::number(38,0) as SIZE,
    BASE_FEE_PER_GAS::number(38,0) as BASE_FEE_PER_GAS,
    HASH::varchar(16777216) as HASH,  -- Dropped downstream; only _HEX variant used in Bronze+
    HASH_HEX::varchar(16777216) as HASH_HEX,
    PARENT_HASH::varchar(16777216) as PARENT_HASH,  -- Dropped downstream; only _HEX variant used in Bronze+
    PARENT_HASH_HEX::varchar(16777216) as PARENT_HASH_HEX,
    MINER::varchar(16777216) as MINER,  -- Dropped downstream; only _HEX variant used in Bronze+
    MINER_HEX::varchar(16777216) as MINER_HEX,
    NONCE::varchar(16777216) as NONCE,  -- Dropped downstream; only _HEX variant used in Bronze+
    NONCE_HEX::varchar(16777216) as NONCE_HEX,
    STATE_ROOT::varchar(16777216) as STATE_ROOT,  -- Dropped downstream; only _HEX variant used in Bronze+
    STATE_ROOT_HEX::varchar(16777216) as STATE_ROOT_HEX,
    TRANSACTIONS_ROOT::varchar(16777216) as TRANSACTIONS_ROOT,  -- Dropped downstream; only _HEX variant used in Bronze+
    TRANSACTIONS_ROOT_HEX::varchar(16777216) as TRANSACTIONS_ROOT_HEX,
    RECEIPTS_ROOT::varchar(16777216) as RECEIPTS_ROOT,  -- Dropped downstream; only _HEX variant used in Bronze+
    RECEIPTS_ROOT_HEX::varchar(16777216) as RECEIPTS_ROOT_HEX,
    -- Sonic-specific columns (not in Kaia)
    BLOB_GAS_USED::number(19,0) as BLOB_GAS_USED,
    EXCESS_BLOB_GAS::number(19,0) as EXCESS_BLOB_GAS,
    PARENT_BEACON_BLOCK_ROOT::varchar(16777216) as PARENT_BEACON_BLOCK_ROOT,  -- varchar like all other BINARY columns at RAW
    PARENT_BEACON_BLOCK_ROOT_HEX::varchar(16777216) as PARENT_BEACON_BLOCK_ROOT_HEX,
    DATE::date as DATE,
    -- Audit timestamps: pipeline-controlled, not from source (dropped from source, regenerated each layer)
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at
from {{ source("SONIC_DUNE", "blocks") }}
where {{ build_date_cte_filter(
    date_column='DATE',
    lookback_days=lookback_days
) }}
-- Returns date filter on incremental, 1=1 on --full-refresh (when lookback_days is none)
