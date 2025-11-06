{{
    config(
        materialized="table",
        snowflake_warehouse="KAIA",
    )
}}


-- https://tokenomist.ai/kaia
-- https://docs.kaia.io/learn/token-economics/token-economy/
WITH burns as (
    SELECT
        date,
        SUM(base_fee_native) as burns_native
    FROM {{ ref("fact_kaia_fees") }}
    GROUP BY 1
),
emissions as (
  SELECT 
    time::date as date,
    COUNT(*) AS blocks
  FROM {{ source("KAIA_DUNE", "blocks") }}
  where time >= '2024-09-28'
  GROUP BY 1
)
, foundation_balance as (
    SELECT
        date,
        foundation_balance
    FROM {{ ref("fact_kaia_foundation_balance") }}
)
SELECT 
    emissions.date,
    5856641747 + SUM(emissions.blocks * 9.6) OVER (ORDER BY emissions.date) - SUM(burns.burns_native) OVER (ORDER BY emissions.date) as total_supply_native,
    5856641747 + SUM(emissions.blocks * 9.6) OVER (ORDER BY emissions.date) - SUM(burns.burns_native) OVER (ORDER BY emissions.date) - foundation_balance.foundation_balance as outstanding_supply_native,
    5856641747 + SUM(emissions.blocks * 9.6) OVER (ORDER BY emissions.date) - SUM(burns.burns_native) OVER (ORDER BY emissions.date) - foundation_balance.foundation_balance as circulating_supply_native
FROM emissions
LEFT JOIN burns USING (date)
LEFT JOIN foundation_balance USING (date)
