{{
    config(
        materialized='table',
        snowflake_warehouse='ETHENA',
        database='ethena',
        schema='core',
        alias='ez_metrics_by_bucket',
    )
}}

SELECT 
    date
    , CASE 
        WHEN LEFT(LOWER(name), 6) = 'ethena' THEN 'Ethena'
        ELSE name
    END AS bucket
    , SUM(balance_native) AS token_holdings
FROM {{ ref("fact_usde_supply_by_holder") }}
GROUP BY 1, 2