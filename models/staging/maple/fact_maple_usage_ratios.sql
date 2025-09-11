{{
    config(
        materialized="table",
        snowflake_warehouse="MAPLE",
    )
}}

WITH 
    max_extraction AS (
        SELECT MAX(extraction_date) AS max_date
        FROM {{source('PROD_LANDING', 'raw_maple_pool_ratios')}}
    )
    , extracted_data AS (
        SELECT 
            f.value:date::date AS date
            , f.value:pool_id::string AS pool_id
            , f.value:utilization::float AS utilization
            , f.value:capital_efficiency::float AS capital_efficiency
            , f.value:xirr_30day::float AS xirr_30day
            , f.value:xirr_7day::float AS xirr_7day    
        FROM {{source('PROD_LANDING', 'raw_maple_pool_ratios')}}, 
            LATERAL FLATTEN(input => source_json) AS f
        WHERE extraction_date = (SELECT max_date FROM max_extraction)
    )
SELECT
    ed.date
    , ed.pool_id
    , ca.pool_name
    , ca.asset AS token 
    , ed.utilization
    , CASE WHEN ed.capital_efficiency > 1 THEN 1 ELSE ed.capital_efficiency END AS capital_efficiency
    , ed.xirr_30day
    , ed.xirr_7day
FROM extracted_data ed
LEFT JOIN {{source('MANUAL_STATIC_TABLES', 'maple_contract_addresses')}} ca ON LOWER(ca.pool_id) = LOWER(ed.pool_id)
WHERE pool_name IN ('Syrup USDC', 'Syrup USDT', 'Blue Chip USDC', 'High Yield Secured Lending Maple Pool USDC1', 'High Yield Corporate Loan USDC1')