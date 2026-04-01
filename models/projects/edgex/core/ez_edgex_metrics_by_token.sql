{{
    config(
        materialized="table",
        snowflake_warehouse="EDGEX",
        database="EDGEX",
        schema="core",
        alias="ez_metrics_by_token",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"]
    )
}}


WITH trading_data AS (
    SELECT 
        date,
        symbol as token,
        SUM(trades) AS txns,
        SUM(volume) AS volume,
        ROW_NUMBER() OVER (PARTITION BY date ORDER BY SUM(volume) DESC) AS rnk
    FROM {{ ref('fact_edgex_trading_data') }}
    GROUP BY 1, 2
)
, funding_rates AS (
    SELECT 
        date,
        token,
        AVG(funding_rate) AS funding_rate
    FROM {{ ref('fact_edgex_funding_rates') }}
    GROUP BY 1, 2
)
, open_interest AS (
    SELECT 
        date,
        symbol as token,
        SUM(open_interest) AS open_interest
    FROM {{ ref('fact_edgex_oi') }}
    GROUP BY 1, 2
)
, pivoted_depth AS (
    SELECT *
    FROM (
        SELECT 
        DAY,
        DEPTH,
        BP
        FROM {{ ref('fact_edgex_depth') }}
    )
    PIVOT (
        MAX(DEPTH)
        FOR BP IN (1, 2, 3)
    )
)
, depth AS (
    SELECT 
        DAY as date,
        'BTC' as token,
        "1" as depth_1bps,
        "2" as depth_2bps,
        "3" as depth_3bps
    FROM pivoted_depth
)
, aggregated_data as (
    SELECT
        trading_data.date,
        CASE
            WHEN rnk <= 10 AND trading_data.token IS NOT NULL THEN trading_data.token
            ELSE 'Other'
        END AS token,
        SUM(txns) AS txns,
        SUM(volume) AS volume,
        SUM(open_interest.open_interest) AS open_interest,
        AVG(funding_rates.funding_rate) AS funding_rate,
        SUM(depth.depth_1bps) AS depth_1bps,
        SUM(depth.depth_2bps) AS depth_2bps,
        SUM(depth.depth_3bps) AS depth_3bps
    FROM trading_data
    left join open_interest
        on trading_data.date = open_interest.date
        and trading_data.token = open_interest.token
    left join funding_rates
        on trading_data.date = funding_rates.date
        and trading_data.token = funding_rates.token
    left join depth
        on trading_data.date = depth.date
        and trading_data.token = depth.token
    GROUP BY 1, 2
)
, date_spine AS (
    {{ custom_date_spine(ctes_list=['aggregated_data'], column_name='token') }}
)

SELECT
    date_spine.date,
    date_spine.token,
    aggregated_data.txns,
    aggregated_data.volume,
    aggregated_data.open_interest,
    aggregated_data.funding_rate,
    aggregated_data.depth_1bps,
    aggregated_data.depth_2bps,
    aggregated_data.depth_3bps
FROM date_spine
LEFT JOIN aggregated_data
    ON date_spine.date = aggregated_data.date
    AND date_spine.token = aggregated_data.token
WHERE {{ filter_null_metrics(['aggregated_data']) }}
ORDER BY date_spine.date, aggregated_data.volume DESC
