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
, open_interest AS (
    SELECT 
        date,
        symbol as token,
        SUM(open_interest) AS open_interest
    FROM {{ ref('fact_edgex_oi') }}
    GROUP BY 1, 2
)
SELECT
    date,
    CASE 
        WHEN rnk <= 10 AND token IS NOT NULL THEN token
        ELSE 'Other'
    END AS token,
    SUM(txns) AS txns,
    SUM(volume) AS volume,
    SUM(open_interest) AS open_interest
FROM trading_data
left join open_interest using (date, token)
GROUP BY 1, 2
ORDER BY date, volume DESC

