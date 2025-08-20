{{
    config(
        materialized='incremental',
        snowflake_warehouse='ETHENA',
        database='ethena',
        schema='core',
        alias='ez_metrics',
        incremental_strategy='merge',
        unique_key='date',
        on_schema_change='append_new_columns',
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        tags=["ez_metrics"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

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
    , ena_fees AS (
        SELECT
            date
            , COALESCE(yf.yield_fees, 0) AS yield_fees
            , COALESCE(cf.collateral_fees, 0) AS collateral_fees
            , COALESCE(yf.other_fee_allocation, 0) AS other_fee_allocation
            , COALESCE(yf.foundation_fee_allocation, 0) + COALESCE(cf.collateral_fees, 0) AS foundation_fee_allocation
            , COALESCE(yf.staking_fee_allocation, 0) AS staking_fee_allocation
        FROM date_spine
        LEFT JOIN {{ ref("fact_ethena_yield_fees") }} yf USING (date)
        LEFT JOIN  {{ ref("fact_ethena_collateral_fees") }} cf USING (date)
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
    , market_data AS (
        {{ get_coingecko_metrics("ethena") }}
    )

SELECT
    date_spine.date
    , 'ethena' AS artemis_id

    -- Standardized Metrics

    -- Market Data
    , market_data.price AS price
    , market_data.market_cap AS market_cap
    , market_data.fdmc AS fdmc
    , market_data.token_volume AS token_volume

    -- Usage Data
    , usde_metrics.stablecoin_dau AS stablecoin_dau
    , usde_metrics.stablecoin_dau AS dau
    , usde_metrics.stablecoin_txns AS stablecoin_txns
    , usde_metrics.stablecoin_txns AS txns
    , tvl.stablecoin_total_supply AS stablecoin_tvl 
    , tvl.stablecoin_total_supply AS tvl

    -- Fee Data
    , ena_fees.collateral_fees AS collateral_fees
    , ena_fees.yield_fees AS yield_fees
    , ena_fees.collateral_fees + ena_fees.yield_fees AS fees
    , ena_fees.other_fee_allocation AS other_fee_allocation
    , ena_fees.foundation_fee_allocation AS foundation_fee_allocation
    , ena_fees.staking_fee_allocation AS staking_fee_allocation

    -- Financial Statements
    , 0 as revenue

    -- Stablecoin Data 
    , tvl.stablecoin_total_supply AS stablecoin_total_supply

    -- Supply Data
    , supply_data.circulating_supply_native AS circulating_supply_native

    -- Turnover Data
    , market_data.token_turnover_circulating AS token_turnover_circulating
    , market_data.token_turnover_fdv AS token_turnover_fdv

    -- Timestamp Columns
    , sysdate() as created_on
    , sysdate() as modified_on
FROM date_spine
LEFT JOIN usde_metrics USING (date)
LEFT JOIN ena_fees USING (date)
LEFT JOIN tvl USING (date)
LEFT JOIN market_data USING (date)
LEFT JOIN supply_data USING (date)
WHERE true 
{{ ez_metrics_incremental("date_spine.date", backfill_date) }}
AND date_spine.date < to_date(sysdate())
ORDER BY 1 DESC
