{{
    config(
        materialized="table",
        snowflake_warehouse="BITTENSOR"
    )
}}

WITH daily_max AS (
    SELECT
        date_trunc('day', timestamp) AS date
        , netuid
        , MAX(tao::NUMBER) AS max_tao_rao  -- highest cumulative value for the day per subnet
    FROM {{ source("PROD_LANDING", "raw_bittensor_events") }}
    WHERE event_name = 'RAORecycledForRegistrationSet'
    GROUP BY date, netuid
)
, daily_deltas AS (
    SELECT
        date
        , netuid
        , GREATEST(max_tao_rao - COALESCE(LAG(max_tao_rao) OVER (PARTITION BY netuid ORDER BY date), 0), 0) AS delta_rao
    FROM daily_max
)
SELECT
    date
    , SUM(delta_rao) / 1e9 AS total_recycled_tao
FROM daily_deltas
GROUP BY date
