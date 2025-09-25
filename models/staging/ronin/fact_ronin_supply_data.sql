{{
    config(
        materialized="table",
        snowflake_warehouse="RONIN",
    )
}}

WITH date_spine AS (
    SELECT date
    FROM {{ ref("dim_date_spine") }}
    WHERE date >= '2022-10-20'
      AND date < TO_DATE(SYSDATE())
),
balances_raw AS (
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
burns_raw AS (
    SELECT
        day AS date,
        BURNED_RON
    FROM {{ ref("fact_ronin_burns") }}
),

burns_cum AS (
    SELECT
        ds.date,
        SUM(COALESCE(bd.BURNED_RON, 0)) 
            OVER (ORDER BY ds.date ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS cumulative_burned_ron_raw
    FROM date_spine ds
    LEFT JOIN burns_raw bd
      ON ds.date = bd.date
),

balances_ff AS (
    SELECT
        ds.date,
        LAST_VALUE(br.treasury_balance IGNORE NULLS)
            OVER (ORDER BY ds.date ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS treasury_balance,
        LAST_VALUE(br.community_incentives IGNORE NULLS)
            OVER (ORDER BY ds.date ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS community_incentives,
        LAST_VALUE(br.ecosystem_funds IGNORE NULLS)
            OVER (ORDER BY ds.date ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS ecosystem_funds,
        LAST_VALUE(br.rewards IGNORE NULLS)
            OVER (ORDER BY ds.date ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS rewards,
        LAST_VALUE(br.sky_mavis IGNORE NULLS)
            OVER (ORDER BY ds.date ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS sky_mavis
    FROM date_spine ds
    LEFT JOIN balances_raw br
      ON ds.date = br.date
),

revenue_ff AS (
    SELECT
        ds.date,
        LAST_VALUE(rr.burns_native IGNORE NULLS)
            OVER (ORDER BY ds.date ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS burns_native,
        LAST_VALUE(rr.revenue IGNORE NULLS)
            OVER (ORDER BY ds.date ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS revenue
    FROM date_spine ds
    LEFT JOIN revenue_raw rr
      ON ds.date = rr.date
),

burns_ff AS (
    SELECT
        date,
        LAST_VALUE(cumulative_burned_ron_raw IGNORE NULLS)
            OVER (ORDER BY date ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS cumulative_burned_ron
    FROM burns_cum
)

SELECT 
    ds.date,
    COALESCE(r.revenue, 0) AS revenue,
    1000000000 AS max_supply_native,
    1000000000 - bb.cumulative_burned_ron AS total_supply_native,
    1000000000
      - COALESCE(bb.cumulative_burned_ron, 0)
      - COALESCE(b.treasury_balance, 0)
      - COALESCE(b.community_incentives, 0)
      - COALESCE(b.ecosystem_funds, 0)
      - COALESCE(b.rewards, 0)
      - COALESCE(b.sky_mavis, 0) AS issued_supply_native,
    1000000000
      - COALESCE(bb.cumulative_burned_ron, 0)
      - COALESCE(b.treasury_balance, 0)
      - COALESCE(b.community_incentives, 0)
      - COALESCE(b.ecosystem_funds, 0)
      - COALESCE(b.rewards, 0)
      - COALESCE(b.sky_mavis, 0) AS circulating_supply_native
FROM date_spine ds
LEFT JOIN balances_ff b 
  ON ds.date = b.date 
LEFT JOIN revenue_ff r 
  ON ds.date = r.date
LEFT JOIN burns_ff bb 
  ON ds.date = bb.date
ORDER BY ds.date
