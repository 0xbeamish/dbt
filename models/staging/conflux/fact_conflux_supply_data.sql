{{
    config(
        materialized="table",
        snowflake_warehouse="CONFLUX",
    )
}}


WITH supply_data AS (
    SELECT 
        date,
        totalIssued,
        totalCirculating,
        totalStaking,
        totalCollateral,
        nullAddressBalance,
        twoYearUnlockBalance,
        fourYearUnlockBalance
    FROM {{ ref("fact_conflux_supply") }}
),

burns AS (
    SELECT 
        date,
        burnt_storage_fee_cfx,
        burnt_gas_fee_cfx,
        burnt_storage_fee_total_cfx,
        burnt_gas_fee_total_cfx
    FROM {{ ref("fact_conflux_burns") }}
)
SELECT 
    date, 
    totalCirculating as total_supply_native, 
    totalCirculating - 2600000000 as issued_supply_native,
    totalCirculating - 2600000000 as circulating_supply_native,
    burnt_gas_fee_cfx + burnt_storage_fee_cfx as burns_native
FROM supply_data
LEFT JOIN {{ ref("fact_conflux_burns") }} USING (date)
