{{
    config(
        materialized='table',
        snowflake_warehouse='ETHENA',
        database='ethena',
        schema='core',
        alias='ez_metrics_by_chain',
    )
}}

WITH 
    date_spine AS (
        SELECT date
        FROM {{ ref("dim_date_spine") }}
        WHERE date between '2023-11-20' and to_date(sysdate())
    )
    , usde_metrics AS (
        SELECT
            date
            , stablecoin_txns
            , stablecoin_dau
        FROM {{ ref("ez_usde_metrics") }}
    )
    , ena_metrics AS (
        SELECT
            date
            , SUM(collateral_fees.collateral_fees) AS collateral_fees
            , SUM(yield_fees.yield_fees) AS yield_fees
        FROM  {{ ref("fact_ethena_yield_fees") }} yield_fees
        LEFT JOIN  {{ ref("fact_ethena_collateral_fees") }} collateral_fees USING(date)
        GROUP BY 1
    )
    , ena_cashflow AS (
        SELECT
            date
            , other_fee_allocation
            , staking_fee_allocation
            , foundation_fee_allocation
        FROM {{ ref("fact_ethena_yield_fees") }}
    )
    , tvl AS (
        SELECT
            date
            , stablecoin_total_supply
        FROM {{ ref("ez_usde_metrics") }}
    )
    , supply_data AS (
        SELECT *
        FROM {{ ref("fact_ethena_supply") }}
    )

SELECT
    date_spine.date
    , 'ethereum' AS chain

    -- Standardized Metrics

    -- Usage Data
    , usde_metrics.stablecoin_dau AS stablecoin_dau
    , usde_metrics.stablecoin_dau AS dau
    , usde_metrics.stablecoin_txns AS stablecoin_txns
    , usde_metrics.stablecoin_txns AS txns
    , tvl.stablecoin_total_supply AS stablecoin_tvl 
    , tvl.stablecoin_total_supply AS tvl

    -- Fee Data
    , COALESCE(ena_metrics.collateral_fees, 0) AS collateral_fees
    , COALESCE(ena_metrics.yield_fees, 0) AS yield_fees
    , COALESCE(ena_metrics.collateral_fees, 0) + COALESCE(ena_metrics.yield_fees, 0) AS fees
    , COALESCE(ena_cashflow.foundation_fee_allocation, 0) AS foundation_fee_allocation
    , COALESCE(ena_cashflow.other_fee_allocation, 0) AS other_fee_allocation
    , COALESCE(ena_cashflow.staking_fee_allocation, 0) AS staking_fee_allocation

    -- Financial Statements
    , 0 as revenue

    -- Stablecoin Data 
    , tvl.stablecoin_total_supply AS stablecoin_total_supply

    -- Supply Data
    , supply_data.circulating_supply_native AS circulating_supply_native

FROM date_spine 
LEFT JOIN usde_metrics USING (date)
LEFT JOIN ena_metrics USING (date)
LEFT JOIN ena_cashflow USING (date)
LEFT JOIN tvl USING (date)
LEFT JOIN supply_data USING (date)
WHERE date < to_date(sysdate())
ORDER BY 1 DESC