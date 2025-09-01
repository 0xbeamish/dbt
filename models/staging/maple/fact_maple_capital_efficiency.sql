{{ 
    config(
        materialized="table",
        snowflake_warehouse="MAPLE",
    )
}}

WITH
    max_extraction AS (
        SELECT MAX(extraction_date) AS max_date
        FROM {{ source("PROD_LANDING", "raw_maple_pool_ratios" ) }}
    ),

    latest_data AS (
        SELECT
            f.value:date::date AS date
            , f.value:pool_id::string AS pool_id
            , f.value:capital_efficiency::float AS capital_efficiency
            , f.value:utilization::float AS utilization
            , f.value:xirr_7day::float AS xirr_7day
            , f.value:xirr_30day::float AS xirr_30day
        FROM {{ source("PROD_LANDING", "raw_maple_pool_ratios") }}, 
            LATERAL FLATTEN(input => source_json) f
        WHERE extraction_date = (SELECT max_date FROM max_extraction)
    )

SELECT 
    ld.date
    , ca.pool_name
    , ca.asset
    , CASE 
        WHEN ld.capital_efficiency > 1 THEN 1 
        ELSE ld.capital_efficiency
    END AS capital_efficiency
    , ld.utilization
FROM latest_data ld 
JOIN {{ source('MANUAL_STATIC_TABLES', 'maple_contract_addresses') }} ca
    ON LOWER(ld.pool_id) = LOWER(ca.pool_id)
WHERE ca.pool_name IN ('Syrup USDT', 'Syrup USDC', 'High Yield Secured Lending Maple Pool USDC1', 'Blue Chip USDC')
ORDER BY 1 DESC
