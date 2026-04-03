{{ 
    config(
        materialized='table',
        database='base',
        schema='core',
        snowflake_warehouse='BASE',
        alias='ez_metrics_by_protocol',
        tags=["ai_agent_enabled", "production"]
    )
}}

WITH pancakeswap AS (
    SELECT
        DATE
        , 'pancakeswap' AS protocol
        , COALESCE(tvl, 0) AS tvl
        , COALESCE(spot_volume, 0) AS spot_volume
        , COALESCE(fees, 0) AS fees
        , CASE WHEN COALESCE(tvl, 0) > 0 THEN COALESCE(spot_volume, 0) / COALESCE(tvl, 0) ELSE 0 END AS capital_efficiency
    FROM {{ ref('ez_pancakeswap_metrics_by_chain') }}
    WHERE chain = 'base'
    ORDER BY 1
)

, uniswap AS (
    SELECT 
        DATE 
        , 'uniswap' AS protocol 
        , COALESCE(tvl, 0) AS tvl
        , COALESCE(spot_volume, 0) AS spot_volume
        , COALESCE(fees, 0) AS fees
        , CASE WHEN COALESCE(tvl, 0) > 0 THEN COALESCE(spot_volume, 0) / COALESCE(tvl, 0) ELSE 0 END AS capital_efficiency
    FROM {{ ref('ez_uniswap_metrics_by_chain') }}
    WHERE chain = 'base'
    ORDER BY 1
)

, aerodrome AS (
    SELECT 
        DATE 
        , 'aerodrome' AS protocol 
        , COALESCE(tvl, 0) AS tvl
        , COALESCE(spot_volume, 0) AS spot_volume
        , COALESCE(fees, 0) AS fees
        , CASE WHEN COALESCE(tvl, 0) > 0 THEN COALESCE(spot_volume, 0) / COALESCE(tvl, 0) ELSE 0 END AS capital_efficiency
    FROM {{ ref('ez_aerodrome_metrics') }}
    ORDER BY 1
)

SELECT * FROM pancakeswap
UNION ALL
SELECT * FROM uniswap 
UNION ALL 
SELECT * FROM aerodrome