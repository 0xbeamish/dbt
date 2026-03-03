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
-- NOTE: ZkSync blocks have 17 cols vs Kaia's 23 — missing STATE_ROOT, TRANSACTIONS_ROOT, RECEIPTS_ROOT
-- RAW is 1:1 with source: do NOT include columns that don't exist in source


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
    HASH::varchar(16777216) as HASH,  -- BINARY kept alongside _HEX; only _HEX used downstream
    HASH_HEX::varchar(16777216) as HASH_HEX,
    PARENT_HASH::varchar(16777216) as PARENT_HASH,  -- BINARY kept alongside _HEX; only _HEX used downstream
    PARENT_HASH_HEX::varchar(16777216) as PARENT_HASH_HEX,
    MINER::varchar(16777216) as MINER,  -- BINARY kept alongside _HEX; only _HEX used downstream
    MINER_HEX::varchar(16777216) as MINER_HEX,
    NONCE::varchar(16777216) as NONCE,  -- BINARY kept alongside _HEX; only _HEX used downstream
    NONCE_HEX::varchar(16777216) as NONCE_HEX,
    -- ZkSync blocks do NOT have: STATE_ROOT, STATE_ROOT_HEX, TRANSACTIONS_ROOT, TRANSACTIONS_ROOT_HEX,
    -- RECEIPTS_ROOT, RECEIPTS_ROOT_HEX — these are NULL-padded in Bronze, not included in RAW
    DATE::date as DATE,
    -- Audit timestamps: Dune has no INSERTED/MODIFIED_TIMESTAMP; we generate our own for lineage tracking
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at
from {{ source("ZKSYNC_DUNE", "blocks") }}
where {{ build_date_cte_filter(
    date_column='DATE',
    lookback_days=lookback_days
) }}
-- Returns date filter on incremental, 1=1 on --full-refresh (when lookback_days is none)
