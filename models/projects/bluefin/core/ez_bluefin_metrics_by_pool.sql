{{
    config(
        materialized="table",
        snowflake_warehouse="BLUEFIN",
        database="bluefin",
        schema="core",
        alias="ez_metrics_by_pool",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

WITH
    spot_volumes AS(
        SELECT
            date, pool_address, SUM(amount_a_swapped_usd) AS volume_usd
        FROM {{ ref("fact_bluefin_spot_volumes") }}
        GROUP BY 1, 2
    )

    , spot_dau_txns AS (
        SELECT date, pool_address, SUM(pool_dau) AS dau, SUM(pool_txns) AS txns
        FROM {{ ref("fact_bluefin_spot_dau_txns") }}
        GROUP BY 1, 2
    )

    , spot_fees_revenue AS (
        SELECT date, pool_address, SUM(fees) AS fees, SUM(foundation_fee_allocation) AS foundation_fee_allocation, SUM(service_fee_allocation) AS service_fee_allocation
        FROM {{ ref("fact_bluefin_spot_fees_revenue") }}
        GROUP BY 1, 2
    )

    , tvl AS (
        SELECT date, pool_address, symbol_a, symbol_b, tvl
        FROM {{ ref("fact_bluefin_spot_tvl") }}
    )
    , date_spine AS (
        {{
            custom_date_spine(
                ctes_list=[
                    'spot_volumes',
                    'spot_dau_txns',
                    'spot_fees_revenue',
                    'tvl'
                ]
                , column_name='pool_address'
            )
        }}
    )

    SELECT
        ds.date,
        ds.pool_address AS pool,
        tvl.symbol_a as token_0_symbol,
        tvl.symbol_b as token_1_symbol,

        -- Standardized Metrics
        -- Usage Metrics
        spot_volumes.volume_usd AS spot_volume,
        spot_dau_txns.dau AS spot_dau,
        spot_dau_txns.txns AS spot_txns,
        tvl.tvl AS spot_tvl,

        -- Fee Metrics
        spot_fees_revenue.fees AS spot_fees,
        spot_fees_revenue.foundation_fee_allocation AS foundation_fee_allocation,
        spot_fees_revenue.service_fee_allocation AS service_fee_allocation
    FROM date_spine ds
    LEFT JOIN spot_volumes
        ON ds.date = spot_volumes.date
        AND ds.pool_address = spot_volumes.pool_address
    LEFT JOIN spot_dau_txns
        ON ds.date = spot_dau_txns.date
        AND ds.pool_address = spot_dau_txns.pool_address
    LEFT JOIN spot_fees_revenue
        ON ds.date = spot_fees_revenue.date
        AND ds.pool_address = spot_fees_revenue.pool_address
    LEFT JOIN tvl
        ON ds.date = tvl.date
        AND ds.pool_address = tvl.pool_address
    WHERE {{ filter_null_metrics(['spot_volumes', 'spot_dau_txns', 'spot_fees_revenue', 'tvl']) }}