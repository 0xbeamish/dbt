{{
    config(
        materialized="table",
        snowflake_warehouse="BLACKHOLE",
        database="BLACKHOLE",
        schema="core",
        alias="ez_metrics_by_chain",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

WITH
    date_spine AS (
        SELECT date_spine.date
        FROM {{ ref('dim_date_spine') }} date_spine
        WHERE date_spine.date >= (SELECT MIN(date) FROM {{ ref('fact_blackhole_metrics') }})
            AND date_spine.date < TO_DATE(SYSDATE())
    )
    , aggregated AS (
        SELECT
            date
            , SUM(volume) AS volume
            , SUM(transactions) AS transactions
            , SUM(dau) AS dau
            , SUM(tvl) AS tvl
            , SUM(fees) AS fees
        FROM {{ ref('fact_blackhole_metrics') }}
        GROUP BY 1
    )

SELECT
    date_spine.date
    , 'blackhole' as artemis_id
    , 'avalanche' as chain
    , aggregated.volume AS spot_volume
    , aggregated.transactions AS spot_txns
    , aggregated.dau AS spot_dau
    , aggregated.tvl AS tvl
    , aggregated.fees AS spot_fees

    -- timestamp columns
    , sysdate() AS created_on
    , sysdate() AS modified_on
FROM date_spine
LEFT JOIN aggregated
    ON date_spine.date = aggregated.date
WHERE true
AND date_spine.date < TO_DATE(SYSDATE())
