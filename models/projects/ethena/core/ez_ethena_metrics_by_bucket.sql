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
    , name AS bucket
    , balance AS token_holdings
FROM {{ ref("fact_usde_supply_by_holder") }}
WHERE LEFT(name, 6) <> 'Ethena'