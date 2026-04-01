{{
    config(
        materialized="table",
        snowflake_warehouse="AFTERMATH",
        database="aftermath",
        schema="core",
        alias="ez_metrics_by_pool",
        group="ez_metrics",
        tags=['ez_metrics', 'ai_agent_enabled', 'production']
    )
}}

WITH
    spot_volumes AS(
        SELECT
            date, pool_address as pool, SUM(amount_a_swapped_usd) AS volume_usd
        FROM {{ ref("fact_aftermath_spot_volumes") }}
        GROUP BY 1, 2
    )

    , spot_dau_txns AS (
        SELECT date, pool_address as pool, SUM(pool_dau) AS dau, SUM(pool_txns) AS txns
        FROM {{ ref("fact_aftermath_spot_dau_txns") }}
        GROUP BY 1, 2
    )

    , spot_fees_revenue AS (
        SELECT date, pool_address as pool, SUM(fees) AS fees, SUM(service_cash_flow) AS service_cash_flow, SUM(foundation_cash_flow) AS foundation_cash_flow
        FROM {{ ref("fact_aftermath_spot_fees_revenues") }}
        GROUP BY 1, 2
    )

    , tvl AS (
        SELECT date, pool_address as pool, symbol_a, symbol_b, tvl
        FROM {{ ref("fact_aftermath_spot_tvl") }}
    )
    , date_spine as (
        {{ custom_date_spine(
            ctes_list=[
                'spot_volumes',
                'tvl',
                'spot_fees_revenue',
                'spot_dau_txns'
            ],
            column_name='pool'
        ) }}
    )

    SELECT
        date_spine.date, 
        date_spine.pool, 
        tvl.symbol_a as token_0_symbol,
        tvl.symbol_b as token_1_symbol,
        spot_volumes.volume_usd AS spot_volume,
        spot_dau_txns.dau AS spot_dau,
        spot_dau_txns.txns AS spot_txns,
        spot_fees_revenue.fees AS spot_fees,
        spot_fees_revenue.service_cash_flow AS service_fee_allocation,
        spot_fees_revenue.foundation_cash_flow AS foundation_fee_allocation,
        tvl.tvl AS tvl
    FROM date_spine
    LEFT JOIN spot_volumes
        ON date_spine.date = spot_volumes.date
        AND date_spine.pool = spot_volumes.pool
    LEFT JOIN spot_dau_txns
        ON date_spine.date = spot_dau_txns.date
        AND date_spine.pool = spot_dau_txns.pool
    LEFT JOIN spot_fees_revenue
        ON date_spine.date = spot_fees_revenue.date
        AND date_spine.pool = spot_fees_revenue.pool
    LEFT JOIN tvl
        ON date_spine.date = tvl.date
        AND date_spine.pool = tvl.pool
    WHERE {{ filter_null_metrics(['spot_volumes', 'spot_dau_txns', 'spot_fees_revenue', 'tvl']) }}