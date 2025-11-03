{{
    config(
        materialized="table",
        snowflake_warehouse="EDGEX",
        database="EDGEX",
        schema="core",
        alias="ez_metrics_by_token",
        tags=["ez_metrics"]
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
SELECT
    date,
    CASE 
        WHEN rnk <= 10 AND token IS NOT NULL THEN token
        ELSE 'Other'
    END AS token,
    SUM(txns) AS txns,
    SUM(volume) AS volume,
    SUM(open_interest) AS open_interest,
    AVG(funding_rate) AS funding_rate,
    SUM(depth_1bps) AS depth_1bps,
    SUM(depth_2bps) AS depth_2bps,
    SUM(depth_3bps) AS depth_3bps
FROM trading_data
left join open_interest using (date, token)
left join funding_rates using (date, token)
left join depth using (date, token)
GROUP BY 1, 2
ORDER BY date, volume DESC
