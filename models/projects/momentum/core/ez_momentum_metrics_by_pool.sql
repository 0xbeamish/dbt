{{
    config(
        enabled=false,
        materialized="table",
        snowflake_warehouse="MOMENTUM",
        database="RESULTS",
        schema="EZ_METRICS_BY_DIMENSION",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

WITH
    spot_volumes AS(
        SELECT
            date, pool_address, SUM(volume_usd) AS spot_volume
        FROM {{ ref("fact_momentum_spot_volume") }}
        GROUP BY 1, 2
    )

    , spot_dau_txns AS (
        SELECT date, pool_address, SUM(pool_dau) AS dau, SUM(pool_txns) AS txns
        FROM {{ ref("fact_momentum_spot_dau_txns") }}
        GROUP BY 1, 2
    )

    , spot_fees_revenue AS (
        SELECT date, pool_address, SUM(fees) AS fees, SUM(service_fee_allocation) AS service_fee_allocation, SUM(foundation_fee_allocation) AS foundation_fee_allocation
        FROM {{ ref("fact_momentum_spot_fees_revenue") }}
        GROUP BY 1, 2
    )

    , tvl AS (
        SELECT date, pool_address, symbol_a, symbol_b, tvl
        FROM {{ ref("fact_momentum_spot_tvl") }}
    )

    , date_spine as (
        {{ custom_date_spine(
            ctes_list=[
                'spot_volumes',
                'spot_dau_txns',
                'spot_fees_revenue',
                'tvl'
            ],
            column_name='pool_address'
        ) }}
    )

    SELECT
        date_spine.date,
        'momentum' as artemis_id,
        date_spine.pool_address AS pool,
        upper(tvl.symbol_a) as token_0_symbol,
        upper(tvl.symbol_b) as token_1_symbol,

        spot_volumes.spot_volume,
        spot_dau_txns.dau AS spot_dau,
        spot_dau_txns.txns AS spot_txns,
        tvl.tvl AS tvl,

        spot_fees_revenue.fees AS fees,
        spot_fees_revenue.service_fee_allocation AS service_fee_allocation,
        spot_fees_revenue.foundation_fee_allocation AS foundation_fee_allocation

    FROM date_spine
    LEFT JOIN spot_volumes
        ON date_spine.date = spot_volumes.date
        AND date_spine.pool_address = spot_volumes.pool_address
    LEFT JOIN spot_dau_txns
        ON date_spine.date = spot_dau_txns.date
        AND date_spine.pool_address = spot_dau_txns.pool_address
    LEFT JOIN spot_fees_revenue
        ON date_spine.date = spot_fees_revenue.date
        AND date_spine.pool_address = spot_fees_revenue.pool_address
    LEFT JOIN tvl
        ON date_spine.date = tvl.date
        AND date_spine.pool_address = tvl.pool_address
    WHERE {{ filter_null_metrics(['spot_volumes', 'spot_dau_txns', 'spot_fees_revenue', 'tvl']) }}