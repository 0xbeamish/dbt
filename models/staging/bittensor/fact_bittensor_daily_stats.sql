{{
    config(
        materialized="incremental",
        incremental_strategy="merge",
        unique_key=["date"],
        snowflake_warehouse="BITTENSOR"
    )
}}

{% set backfill_date = var("backfill_date", None) %}

WITH source_data AS (
    SELECT
        BLOCK_NUMBER,
        TIMESTAMP,
        CAST(date_trunc('day', TIMESTAMP) AS date) AS date,
        ISSUED,
        STAKED,
        SUBNET_LOCKED,
        FREE,
        ACCOUNTS,
        BALANCE_HOLDERS,
        EXTRINSICS,
        TRANSFERS,
        SUBNETS,
        SUBNET_REGISTRATION_COST,
        STAKED_ALPHA,
        STAKED_ROOT,
        STAKED_ROOT_ON_KEEP,
        STAKED_ROOT_ON_SWAP
    FROM {{ source("DLT_LANDING_DAILY_STATS", "raw_bittensor_daily_stats") }}
    WHERE TIMESTAMP >= '2023-03-20'
    {% if backfill_date %}
        AND date(TIMESTAMP) >= to_date('{{ backfill_date }}')
    {% elif is_incremental() %}
        AND date(TIMESTAMP) >= dateadd('day', -3, (SELECT max(date) FROM {{ this }}))
    {% endif %}
)

SELECT
    date,
    BLOCK_NUMBER,
    TIMESTAMP,
    ISSUED,
    STAKED,
    SUBNET_LOCKED,
    FREE,
    ACCOUNTS,
    BALANCE_HOLDERS,
    EXTRINSICS,
    TRANSFERS,
    SUBNETS,
    SUBNET_REGISTRATION_COST,
    STAKED_ALPHA,
    STAKED_ROOT,
    STAKED_ROOT_ON_KEEP,
    STAKED_ROOT_ON_SWAP
FROM source_data

