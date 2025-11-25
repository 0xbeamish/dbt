{{
    config(
        materialized="incremental",
        incremental_strategy="merge",
        unique_key=["date"],
        snowflake_warehouse="BITTENSOR"
    )
}}

{% set backfill_date = var("backfill_date", None) %}

WITH daily_stats AS (
    SELECT
        date,
        BLOCK_NUMBER,
        ISSUED,
        STAKED_ALPHA,
        STAKED_ROOT,
        STAKED,
        SUBNET_REGISTRATION_COST
    FROM {{ ref('fact_bittensor_daily_stats') }}
    WHERE date >= '2023-03-20'
    {% if backfill_date %}
        AND date >= to_date('{{ backfill_date }}')
    {% elif is_incremental() %}
        AND date >= dateadd('day', -3, (SELECT max(date) FROM {{ this }}))
    {% endif %}
)
, supply_metrics AS (
    SELECT
        date,
        BLOCK_NUMBER,
        TRY_TO_DECIMAL(ISSUED, 38, 0) / 1e9 AS total_issuance_native,
        TRY_TO_DECIMAL(STAKED_ALPHA, 38, 0) / 1e9 AS staked_alpha,
        TRY_TO_DECIMAL(STAKED_ROOT, 38, 0) / 1e9 AS staked_root,
        TRY_TO_DECIMAL(STAKED, 38, 0) / 1e9 AS staked,
        TRY_TO_DECIMAL(SUBNET_REGISTRATION_COST, 38, 0) / 1e9 AS subnet_registration_cost
    FROM daily_stats
)
, date_spine AS (
    {{ custom_date_spine(ctes_list=['supply_metrics']) }}
)
, joined_data AS (
    SELECT
        date_spine.date,
        supply_metrics.BLOCK_NUMBER,
        supply_metrics.total_issuance_native,
        supply_metrics.total_issuance_native AS outstanding_supply_native,
        supply_metrics.total_issuance_native AS circulating_supply_native,
        supply_metrics.total_issuance_native AS total_supply_native,
        supply_metrics.staked_alpha,
        supply_metrics.staked_root,
        supply_metrics.staked,
        supply_metrics.subnet_registration_cost
    FROM date_spine
    LEFT JOIN supply_metrics
        ON date_spine.date = supply_metrics.date
)

SELECT
    date,
    total_issuance_native,
    outstanding_supply_native,
    circulating_supply_native,
    total_supply_native,
    staked_alpha,
    staked_root,
    staked,
    LEAST(subnet_registration_cost, 19000) AS subnet_registration_cost,
    BLOCK_NUMBER - LAG(BLOCK_NUMBER) OVER (ORDER BY date) AS blocks_produced
FROM joined_data
