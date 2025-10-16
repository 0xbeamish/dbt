{{
    config(
        materialized="table",
        snowflake_warehouse="CELESTIA"
    )
}}


-- https://tokenomist.ai/celestia
-- https://docs.celestia.org/learn/staking-governance-supply 
SELECT
  date,
  total_supply_native,
  total_supply_native - total_premine as outstanding_supply_native,
  gross_emissions_native + (premine_unlocked_sched) AS remaining_locked_premine,
  circulating_supply_native - (premine_unlocked_sched) AS circulating_supply_native
FROM (
  SELECT
    date,
    circulating_supply_native,
    gross_emissions_native, 
    1000000000 + SUM(gross_emissions_native) OVER (ORDER BY date) AS total_supply_native,
    267900000 AS total_premine,
    CASE
      WHEN date < DATE '2024-10-31' THEN 0.25 * 267900000
      WHEN date >= DATE '2027-10-31' THEN 1.00 * 267900000
      ELSE
        0.25 * 267900000
        + 0.75 * 267900000
          * (DATEDIFF('day', DATE '2024-10-31', date)::FLOAT
             / NULLIF(DATEDIFF('day', DATE '2024-10-31', DATE '2027-10-31'), 0))
    END AS premine_unlocked_sched
  FROM {{ ref("fact_celestia_supply_data") }}
)
ORDER BY date