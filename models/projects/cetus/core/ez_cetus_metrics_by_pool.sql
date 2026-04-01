{{
    config(
        materialized="table",
        snowflake_warehouse="CETUS",
        database="cetus",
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
        FROM {{ ref("fact_cetus_spot_volume") }}
        GROUP BY 1, 2
    )

    , spot_dau_txns AS (
        SELECT date, pool_address, SUM(pool_dau) AS dau, SUM(pool_txns) AS txns
        FROM {{ ref("fact_cetus_spot_dau_txns") }}
        GROUP BY 1, 2
    )

    , spot_fees_revenue AS (
        SELECT date, pool_address, SUM(fees) AS fees, SUM(service_fee_allocation) AS service_fee_allocation, SUM(foundation_fee_allocation) AS foundation_fee_allocation
        FROM {{ ref("fact_cetus_spot_fees_revenue") }}
        GROUP BY 1, 2
    )

    , tvl AS (
        SELECT date, pool_address, symbol_a, symbol_b, tvl
        FROM {{ ref("fact_cetus_spot_tvl") }}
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
        ds.date
        , 'cetus' as artemis_id
        , ds.pool_address as pool
        , tvl.symbol_a as token_0_symbol
        , tvl.symbol_b as token_1_symbol

        -- Standardized Metrics

        -- Usage Data
        , spot_dau_txns.dau as spot_dau
        , spot_dau_txns.dau as dau
        , spot_dau_txns.txns as spot_txns
        , spot_dau_txns.txns as txns
        , tvl.tvl as spot_tvl
        , spot_volumes.volume_usd as spot_volume

        -- Fee Data
        , spot_fees_revenue.fees as spot_fees
        , spot_fees_revenue.service_fee_allocation as lp_fee_allocation
        , spot_fees_revenue.foundation_fee_allocation as foundation_fee_allocation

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