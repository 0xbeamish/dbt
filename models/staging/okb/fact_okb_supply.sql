{{
    config(
        materialized="table",
        snowflake_warehouse="OKB",
    )
}}

SELECT
    ds.date
    , 300e6 as max_supply_native
    , cumulative_buyback_native
    , 300e6 as total_supply_native
    , 300e6 - cumulative_buyback_native as issued_supply_native
    , 300e6 - cumulative_buyback_native as circulating_supply_native
FROM {{ ref("fact_okb_buybacks") }} ds