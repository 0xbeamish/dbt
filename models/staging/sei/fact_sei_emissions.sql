{{
    config(
        materialized='table',
        snowflake_warehouse='SEI',
    )
}}

-- SEI Flipside GOV sources deprecated (cosmos staking rewards)
-- This model preserves existing data from prod
-- No new data will be added since Flipside is no longer available

SELECT
    date,
    rewards_amount
FROM pc_dbt_db.prod.fact_sei_emissions
