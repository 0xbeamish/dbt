{{
    config(
        materialized="table",
        snowflake_warehouse="RONIN",
    )
}}

WITH balances AS (
    SELECT
        date,
        treasury_balance,
        community_incentives,
        ecosystem_funds,
        rewards,
        sky_mavis
    FROM {{ ref("fact_ronin_balances") }}
),
revenue_raw AS (
    SELECT
        date,
        burns_native,
        revenue
    FROM {{ ref("fact_ronin_revenue") }}
),
burns AS (
    SELECT
        day as date,
        cumulative_burned_ron
    FROM {{ ref("fact_ronin_burns") }}
),
revenue AS (
    SELECT
        date,
        LAST_VALUE(burns_native IGNORE NULLS) 
            OVER (ORDER BY date ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS burns_native,
        revenue
    FROM revenue_raw
)
SELECT 
    b.date,
    r.revenue,
    1000000000 AS max_supply_native,
    1000000000 - bb.cumulative_burned_ron AS total_supply_native,
    1000000000 - bb.cumulative_burned_ron - b.treasury_balance - b.community_incentives - b.ecosystem_funds - b.rewards - b.sky_mavis AS issued_supply_native,
    1000000000 - bb.cumulative_burned_ron - b.treasury_balance - b.community_incentives - b.ecosystem_funds - b.rewards - b.sky_mavis AS circulating_supply_native
FROM balances b
JOIN revenue r USING(date)
JOIN burns bb USING(date)
