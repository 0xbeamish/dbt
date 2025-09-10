{{ config(materialized="table", snowflake_warehouse="APTOS") }}

WITH 
    date_spine AS (
        SELECT date
        FROM {{ ref("dim_date_spine") }}
        WHERE date >= (SELECT min(date) FROM {{ source("MANUAL_STATIC_TABLES", "aptos_monthly_supply_data") }})
        AND date < to_date(sysdate())
    )
    , manual_supply AS (
        SELECT
            ds.date
            , LAST_VALUE(foundation_owned_supply IGNORE NULLS) OVER (ORDER BY date ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS foundation_owned_supply
            , LAST_VALUE(unvested_supply IGNORE NULLS) OVER (ORDER BY date ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS unvested_supply
        FROM date_spine ds
        LEFT JOIN {{ source("MANUAL_STATIC_TABLES", "aptos_monthly_supply_data") }} ms USING (date)
    )
    , burned_supply AS (
        SELECT
            date
            , SUM(COALESCE(gas, 0)) OVER (ORDER BY date) AS cumulative_burned_supply_native
        FROM {{ ref("fact_aptos_daa_txns_gas_gas_usd_revenue") }}
    )
    , storage_rebates AS (
        SELECT  
            date
            , SUM(COALESCE(storage_fee_refund_native, 0)) OVER (ORDER BY date) AS cumulative_storage_rebates_native
        FROM {{ ref("fact_aptos_storage_fees") }}
    )
SELECT 
    ds.date
    , bs.cumulative_burned_supply_native
    , sr.cumulative_storage_rebates_native
    , ms.foundation_owned_supply
    , ms.unvested_supply
    , 1000000000 AS max_supply_native
    , max_supply_native - COALESCE(bs.cumulative_burned_supply_native, 0) + COALESCE(sr.cumulative_storage_rebates_native, 0) AS total_supply_native
    , total_supply_native - ms.foundation_owned_supply AS issued_supply_native
    , CASE 
        WHEN issued_supply_native - ms.unvested_supply < 0 THEN 0 
        ELSE issued_supply_native - ms.unvested_supply 
    END AS circulating_supply_native
FROM date_spine ds
LEFT JOIN manual_supply ms USING (date)
LEFT JOIN burned_supply bs USING (date)
LEFT JOIN storage_rebates sr USING (date)
ORDER BY date DESC