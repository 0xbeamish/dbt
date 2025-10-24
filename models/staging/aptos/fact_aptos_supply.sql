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
            date
            , community
            , core_contributors
            , investors
            , foundation
            , core_contributors - investors as vested_insider_supply_sparse
            , (190000000 + 134800000) - LAST_VALUE(vested_insider_supply_sparse IGNORE NULLS) OVER (ORDER BY date ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS unvested_insider_supply

            -- Foundation owned supply
            , 675200000 - 100000000 - 23454750 as foundation_owned_supply -- Total foundation owned supply - Aptos Labs owned supply - Initial airdrop
            , 100000000 as aptos_labs_owned_supply
            , 23454750 as initial_airdrop -- https://aptosnetwork.com/currents/aptos-airdrop-announcement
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
    , emissions AS (
        SELECT 
            block_timestamp::date as date,
            sum(reward_amount/1e8) as emissions_native,
            sum(emissions_native) over (order by block_timestamp::date) as emissions_native_cumul
        FROM {{ ref("fact_aptos_emissions") }}
        GROUP BY 1
    )
SELECT 
    ds.date
    , bs.cumulative_burned_supply_native
    , sr.cumulative_storage_rebates_native
    , em.emissions_native
    , em.emissions_native_cumul
    , ms.foundation_owned_supply
    , ms.unvested_insider_supply
    , ms.initial_airdrop
    , 1000000000 + em.emissions_native_cumul AS max_supply_native
    , max_supply_native - COALESCE(bs.cumulative_burned_supply_native, 0) + COALESCE(sr.cumulative_storage_rebates_native, 0) AS total_supply_native
    , total_supply_native - ms.foundation_owned_supply AS issued_supply_native
    , issued_supply_native - ms.unvested_insider_supply AS circulating_supply_native
FROM date_spine ds
LEFT JOIN manual_supply ms USING (date)
LEFT JOIN burned_supply bs USING (date)
LEFT JOIN storage_rebates sr USING (date)
LEFT JOIN emissions em using (date)
ORDER BY date DESC