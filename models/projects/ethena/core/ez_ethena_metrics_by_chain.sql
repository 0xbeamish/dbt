{{
    config(
        materialized='table',
        snowflake_warehouse='ETHENA',
        database='ethena',
        schema='core',
        alias='ez_metrics_by_chain',
        tags=["ai_agent_enabled", "production"]
    )
}}

WITH 
    usde_metrics AS (
        SELECT
            date
            , 'ethereum' AS chain
            , stablecoin_txns
            , stablecoin_dau
        FROM {{ ref("ez_usde_metrics") }}
    )
    , ena_metrics AS (
        SELECT
            date
            , 'ethereum' AS chain
            , SUM(collateral_fees.collateral_fees) AS collateral_fees
            , SUM(yield_fees.yield_fees) AS yield_fees
        FROM  {{ ref("fact_ethena_yield_fees") }} yield_fees
        LEFT JOIN  {{ ref("fact_ethena_collateral_fees") }} collateral_fees USING(date)
        GROUP BY 1
    )
    , ena_cashflow AS (
        SELECT
            date
            , 'ethereum' AS chain
            , other_fee_allocation
            , staking_fee_allocation
            , foundation_fee_allocation
        FROM {{ ref("fact_ethena_yield_fees") }}
    )
    , tvl AS (
        SELECT
            date
            , 'ethereum' AS chain
            , tvl
        FROM {{ ref("ez_ethena_metrics") }}
    )   
    , supply_data AS (
        SELECT
            date
            , 'ethereum' AS chain
            , circulating_supply_native
        FROM {{ ref("fact_ethena_supply") }}
    )
    , stablecoin_supply AS (
        WITH
            usde_supply AS (
                SELECT
                    date
                    , chain
                    , SUM(supply) AS usde_supply_native
                FROM {{ ref("fact_usde_supply_by_chain") }}
                GROUP BY 1, 2
            )
            , usdtb_supply AS (
                SELECT
                    date
                    , 'ethereum' AS chain
                    , SUM(usdtb_supply_native) AS usdtb_supply_native
                FROM {{ ref("fact_usdtb_supply_tvl") }}
                GROUP BY 1, 2
            )
        SELECT
            COALESCE(usde_supply.date, usdtb_supply.date) AS date
            , COALESCE(LOWER(usde_supply.chain), LOWER(usdtb_supply.chain)) AS chain
            , SUM(COALESCE(usde_supply.usde_supply_native, 0)) AS usde_supply
            , SUM(COALESCE(usdtb_supply.usdtb_supply_native, 0))
            , SUM(COALESCE(usde_supply.usde_supply_native, 0)) + SUM(COALESCE(usdtb_supply.usdtb_supply_native, 0)) AS total_stablecoin_supply
        FROM usde_supply
        FULL OUTER JOIN usdtb_supply 
            ON usdtb_supply.date = usde_supply.date AND LOWER(usdtb_supply.chain) = LOWER(usde_supply.chain)
        GROUP BY 1, 2
    ) 
    , date_chain_spine AS (
        SELECT date, chain
        FROM {{ ref("dim_date_spine") }}
        CROSS JOIN (SELECT DISTINCT chain FROM stablecoin_supply)
        WHERE date between '2023-11-20' and to_date(sysdate())
    )
SELECT
    date_chain_spine.date
    , date_chain_spine.chain

    -- Standardized Metrics

    -- Usage Data
    , COALESCE(usde_metrics.stablecoin_dau, 0) AS stablecoin_dau
    , COALESCE(usde_metrics.stablecoin_dau, 0) AS dau
    , COALESCE(usde_metrics.stablecoin_txns, 0) AS stablecoin_txns
    , COALESCE(usde_metrics.stablecoin_txns, 0) AS txns
    , COALESCE(tvl.tvl, 0) AS stablecoin_tvl 
    , COALESCE(tvl.tvl, 0) AS tvl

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
    , COALESCE(stablecoin_supply.total_stablecoin_supply, 0) AS stablecoin_total_supply

    -- Supply Data
    , COALESCE(supply_data.circulating_supply_native, 0) AS circulating_supply_native

FROM date_chain_spine 
LEFT JOIN usde_metrics USING (date, chain)
LEFT JOIN ena_metrics USING (date, chain)
LEFT JOIN ena_cashflow USING (date, chain)
LEFT JOIN tvl USING (date, chain)
LEFT JOIN supply_data USING (date, chain)
LEFT JOIN stablecoin_supply USING (date, chain)
WHERE date < to_date(sysdate())
ORDER BY 1 DESC