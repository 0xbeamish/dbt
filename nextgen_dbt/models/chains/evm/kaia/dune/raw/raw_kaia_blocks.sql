{{ config(
    alias="fact_blocks",
    materialized="incremental",
    unique_key=["NUMBER"],
    incremental_strategy="merge",
    snowflake_warehouse="NEXT_GEN_XL",
    database="RAW",
    schema="KAIA"
) }}

-- RAW layer: Incremental table over Dune source with explicit type enforcement
-- Explicitly list columns to prevent schema drift and force errors on upstream changes
-- Incremental: 5-day lookback to ensure data availability
-- Test mode: Use --vars '{"test_mode": true}' to limit data to last 14 days
--            Or override with --vars '{"test_mode": true, "test_start_date": "2024-01-01", "test_end_date": "2024-01-02"}'

{% set lookback_days = var('lookback_days', 3) %}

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
    DATE::date as DATE
from {{ source("KAIA_DUNE", "blocks") }}
where {{ date_based_incremental_filter(
    date_column='DATE',
    lookback_days=lookback_days
) }}
  and {{ test_mode_filter(timestamp_column='DATE') }}
