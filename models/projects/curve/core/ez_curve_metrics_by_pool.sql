{{
    config(
        materialized="table",
        snowflake_warehouse="CURVE",
        database="curve",
        schema="core",
        alias="ez_metrics_by_pool",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with
    trading_volume_pool as (
       {{
            dbt_utils.union_relations(
                relations=[
                    ref("fact_curve_arbitrum_daily_trading_metrics"),
                    ref("fact_curve_avalanche_daily_trading_metrics"),
                    ref("fact_curve_ethereum_daily_trading_metrics"),
                    ref("fact_curve_optimism_daily_trading_metrics"),
                    ref("fact_curve_polygon_daily_trading_metrics"),
                ],
            )
        }}
    ),
    tvl_by_pool as (
       {{
            dbt_utils.union_relations(
                relations=[
                    ref("fact_curve_arbitrum_tvl_by_pool"),
                    ref("fact_curve_avalanche_tvl_by_pool"),
                    ref("fact_curve_ethereum_tvl_by_pool"),
                    ref("fact_curve_optimism_tvl_by_pool"),
                    ref("fact_curve_polygon_tvl_by_pool"),
                ],
            )
        }}
    )
    , date_spine as (
        select date_spine.date, dimensions.chain, dimensions.pool
        from {{ ref('dim_date_spine') }} date_spine
        cross join (select distinct chain, pool from tvl_by_pool) dimensions
        where date_spine.date >= (select min(date) from tvl_by_pool)
        and date_spine.date < to_date(sysdate())
    )

select
    date_spine.date
    , 'curve' as artemis_id
    , date_spine.pool

    --Usage Data
    , trading_volume_pool.unique_traders as spot_dau
    , trading_volume_pool.unique_traders as dau
    , tvl_by_pool.tvl
    , trading_volume_pool.trading_volume as spot_volume
    , trading_volume_pool.gas_cost_native
    , trading_volume_pool.gas_cost_usd as gas_cost

    --Fee Data
    , trading_volume_pool.trading_fees as spot_fees
    , trading_volume_pool.trading_fees as fees

    --Fee Allocation
    , trading_volume_pool.trading_fees * 0.5 as staking_fee_allocation
    , trading_volume_pool.trading_fees * 0.5 as lp_fee_allocation

from date_spine
left join tvl_by_pool
    on date_spine.date = tvl_by_pool.date
    and date_spine.chain = tvl_by_pool.chain
    and date_spine.pool = tvl_by_pool.pool
left join trading_volume_pool
    on date_spine.date = trading_volume_pool.date
    and date_spine.chain = trading_volume_pool.chain
    and date_spine.pool = trading_volume_pool.pool
where {{ filter_null_metrics(['tvl_by_pool', 'trading_volume_pool']) }}