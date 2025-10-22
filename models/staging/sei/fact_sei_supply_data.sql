{{
    config(
        materialized="table",
        snowflake_warehouse="SEI",
    )
}}

WITH raw_data AS (
    SELECT
        date,
        private_cumulative_supply,
        binance_cumulative_supply,
        team_cumulative_supply,
        NULLIF(foundation_cumulative_supply, 0) as foundation_cumulative_supply,
        eco_system_cumulative_supply,
        premine_unlocks_native,
        net_change_native as net_supply_change_native,
        circulating_supply_native,
        burns_native
    FROM {{ source('MANUAL_STATIC_TABLES', 'sei_daily_supply_data') }}
),
forward_filled AS (
    SELECT
        date,
        private_cumulative_supply,
        binance_cumulative_supply,
        team_cumulative_supply,
        COALESCE(
            foundation_cumulative_supply,
            LAG(foundation_cumulative_supply) IGNORE NULLS OVER (ORDER BY date)
        ) as foundation_cumulative_supply,
        eco_system_cumulative_supply,
        premine_unlocks_native,
        net_supply_change_native,
        1000000000 as total_supply_native,
        circulating_supply_native,
        burns_native
    FROM raw_data
)
SELECT * FROM forward_filled