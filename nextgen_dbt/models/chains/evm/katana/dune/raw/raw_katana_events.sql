{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_events",
    materialized="incremental",
    unique_key="BLOCK_DATE",
    incremental_strategy="delete+insert",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'BLOCK_DATE')],
    snowflake_warehouse='NEXTGEN_KATANA_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_KATANA_SMALL', 'NEXTGEN_KATANA_XL')],
    full_refresh=var("allow_full_refresh_chains", false),
    database="RAW",
    schema="KATANA",
    group="katana"
) }}

-- RAW layer: Incremental table over Dune source (ZKSYNC_DUNE.KATANA.LOGS) with explicit type enforcement.
-- Explicitly list columns to prevent schema drift and force errors on upstream changes.
-- Incremental: Uses get_lookback_days() for consistent date filtering.
-- Dev runs: Use --vars '{"test_mode": true}' for 1-day window + small warehouse.
-- Custom: Use --vars '{"lookback_days": 7}' to override window size.

-- Column order matches Dune logs table.
-- Explicit type casting is for type safety only (no LOWER(), no CONVERT_TIMEZONE(), etc.).
-- DUNE SIMPLIFICATION: BLOCK_DATE, TX_FROM_HEX, TX_TO_HEX already in logs.
-- Note: Dune exposes native-format columns as BINARY and _HEX columns as TEXT. We cast the
-- native BINARY columns through ::varchar via ::hex-ish routes where useful; bronze/gold use
-- the TEXT _HEX variants exclusively (matches the clean_dune_evm_events macro legacy contract).
select
    BLOCK_TIME::timestamp_ntz as BLOCK_TIME,
    BLOCK_NUMBER::number(38,0) as BLOCK_NUMBER,
    BLOCK_HASH::varchar(16777216) as BLOCK_HASH,
    BLOCK_HASH_HEX::varchar(16777216) as BLOCK_HASH_HEX,
    CONTRACT_ADDRESS::varchar(16777216) as CONTRACT_ADDRESS,
    CONTRACT_ADDRESS_HEX::varchar(16777216) as CONTRACT_ADDRESS_HEX,
    TOPIC0::varchar(16777216) as TOPIC0,
    TOPIC0_HEX::varchar(16777216) as TOPIC0_HEX,
    TOPIC1::varchar(16777216) as TOPIC1,
    TOPIC1_HEX::varchar(16777216) as TOPIC1_HEX,
    TOPIC2::varchar(16777216) as TOPIC2,
    TOPIC2_HEX::varchar(16777216) as TOPIC2_HEX,
    TOPIC3::varchar(16777216) as TOPIC3,
    TOPIC3_HEX::varchar(16777216) as TOPIC3_HEX,
    DATA::varchar(16777216) as DATA,
    DATA_HEX::varchar(16777216) as DATA_HEX,
    TX_HASH::varchar(16777216) as TX_HASH,
    TX_HASH_HEX::varchar(16777216) as TX_HASH_HEX,
    INDEX::number(38,0) as INDEX,
    TX_INDEX::number(38,0) as TX_INDEX,
    BLOCK_DATE::date as BLOCK_DATE,
    TX_FROM::varchar(16777216) as TX_FROM,
    TX_FROM_HEX::varchar(16777216) as TX_FROM_HEX,
    TX_TO::varchar(16777216) as TX_TO,
    TX_TO_HEX::varchar(16777216) as TX_TO_HEX,
    -- Audit timestamps (matches Bronze/Silver/Gold pattern)
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at
from {{ source("KATANA_DUNE", "logs") }}
where {{ build_date_cte_filter(
    date_column='BLOCK_DATE',
    lookback_days=lookback_days
) }}
-- Returns date filter on incremental, 1=1 on --full-refresh (when lookback_days is none)
