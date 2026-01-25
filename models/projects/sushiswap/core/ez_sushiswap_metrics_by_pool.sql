{{
    config(
        materialized="table",
        snowflake_warehouse="SUSHISWAP_SM",
        database="sushiswap",
        schema="core",
        alias="ez_metrics_by_pool",
        tags=["ez_metrics"],
    )
}}

with
    trading_volume_pool as (
        {{
            dbt_utils.union_relations(
                relations=[
                    ref("fact_sushiswap_v2_arbitrum_trading_vol_fees_traders_by_pool"),
                    ref("fact_sushiswap_v2_avalanche_trading_vol_fees_traders_by_pool"),
                    ref("fact_sushiswap_v2_bsc_trading_vol_fees_traders_by_pool"),
                    ref("fact_sushiswap_v2_ethereum_trading_vol_fees_traders_by_pool"),
                    ref("fact_sushiswap_v2_gnosis_trading_vol_fees_traders_by_pool"),
                    ref("fact_sushiswap_v2_polygon_trading_vol_fees_traders_by_pool"),
                ],
            )
        }}
    ),
    tvl_by_pool as (
       {{
            dbt_utils.union_relations(
                relations=[
                    ref("fact_sushiswap_v2_gnosis_tvl_by_pool"),
                    ref("fact_sushiswap_v2_ethereum_tvl_by_pool"),
                    ref("fact_sushiswap_v2_bsc_tvl_by_pool"),
                    ref("fact_sushiswap_v2_avalanche_tvl_by_pool"),
                    ref("fact_sushiswap_v2_arbitrum_tvl_by_pool"),
                    ref("fact_sushiswap_v2_polygon_tvl_by_pool"),
                ],
            )
        }}
    )
    , date_spine as (
        select date_spine.date, dimensions.chain, dimensions.version, dimensions.pool, dimensions.token_0, dimensions.token_0_symbol, dimensions.token_1, dimensions.token_1_symbol
        from {{ ref('dim_date_spine') }} date_spine
        cross join (select distinct chain, version, pool, token_0, token_0_symbol, token_1, token_1_symbol from tvl_by_pool) dimensions
        where date_spine.date >= (select min(date) from tvl_by_pool)
        and date_spine.date < to_date(sysdate())
    )

select
    date_spine.date
    , 'sushiswap' as artemis_id
    , date_spine.pool

    , date_spine.token_0
    , date_spine.token_0_symbol
    , date_spine.token_1
    , date_spine.token_1_symbol

    --Usage Data
    , tvp.unique_traders as spot_dau
    , tvp.unique_traders as dau
    , tvl_by_pool.tvl
    , tvp.trading_volume as spot_volume
    , tvp.gas_cost_native
    , tvp.gas_cost_usd as gas_cost

    --Fee Data
    , tvp.trading_fees as spot_fees
    , tvp.trading_fees as fees

    --Fee Allocation
    , case
        when date_spine.date between '2023-01-23' and '2024-01-23' THEN
            tvp.trading_fees * 0.0030
        else
            tvp.trading_fees * 0.0025 / 0.0030
    end as lp_fee_allocation
    , case
        when date_spine.date between '2023-01-23' and '2024-01-23' THEN
            0
        else
            tvp.trading_fees * 0.0005 / 0.0030
    end as staking_fee_allocation


from date_spine
left join tvl_by_pool
    on date_spine.date = tvl_by_pool.date
    and date_spine.chain = tvl_by_pool.chain
    and date_spine.version = tvl_by_pool.version
    and date_spine.pool = tvl_by_pool.pool
left join trading_volume_pool tvp
    on date_spine.date = tvp.date
    and date_spine.chain = tvp.chain
    and date_spine.version = tvp.version
    and date_spine.pool = tvp.pool
where {{ filter_null_metrics(['tvl_by_pool', 'tvp']) }}