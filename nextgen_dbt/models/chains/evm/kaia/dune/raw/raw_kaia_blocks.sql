{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_blocks",
    materialized="incremental",
    unique_key=["NUMBER"],
    incremental_strategy="merge",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'DATE')],
    merge_exclude_columns=["NUMBER", "ingested_at"],
    snowflake_warehouse='NEXTGEN_KAIA_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_KAIA_SMALL', 'NEXTGEN_KAIA_XL')],
    full_refresh=var("allow_full_refresh_chains", false),
    database="RAW",
    schema="KAIA",
    group="kaia"
) }}

-- RAW layer: Incremental table over Dune source with explicit type enforcement
-- Explicitly list columns to prevent schema drift and force errors on upstream changes
-- Incremental: Uses get_lookback_days() for consistent date filtering
-- Dev runs: Use --vars '{"test_mode": true}' for 1-day window + small warehouse
-- Custom: Use --vars '{"lookback_days": 7}' to override window size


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
    HASH::varchar(16777216) as HASH,
    HASH_HEX::varchar(16777216) as HASH_HEX,
    PARENT_HASH::varchar(16777216) as PARENT_HASH,
    PARENT_HASH_HEX::varchar(16777216) as PARENT_HASH_HEX,
    MINER::varchar(16777216) as MINER,
    MINER_HEX::varchar(16777216) as MINER_HEX,
    NONCE::varchar(16777216) as NONCE,
    NONCE_HEX::varchar(16777216) as NONCE_HEX,
    STATE_ROOT::varchar(16777216) as STATE_ROOT,
    STATE_ROOT_HEX::varchar(16777216) as STATE_ROOT_HEX,
    TRANSACTIONS_ROOT::varchar(16777216) as TRANSACTIONS_ROOT,
    TRANSACTIONS_ROOT_HEX::varchar(16777216) as TRANSACTIONS_ROOT_HEX,
    RECEIPTS_ROOT::varchar(16777216) as RECEIPTS_ROOT,
    RECEIPTS_ROOT_HEX::varchar(16777216) as RECEIPTS_ROOT_HEX,
    DATE::date as DATE,
    -- Audit timestamps (matches Bronze/Silver/Gold pattern)
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at
from {{ source("KAIA_DUNE", "blocks") }}
where {{ build_date_cte_filter(
    date_column='DATE',
    lookback_days=lookback_days
) }}
-- Returns date filter on incremental, 1=1 on --full-refresh (when lookback_days is none)
