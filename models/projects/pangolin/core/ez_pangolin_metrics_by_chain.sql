{{
    config(
        materialized="table",
        snowflake_warehouse="PANGOLIN",
        database="RESULTS",
        schema="EZ_METRICS_BY_DIMENSION",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"]
    )
}}

-- Pangolin metrics broken down by chain
-- Currently only Avalanche, but structure allows future expansion

with
    trading_metrics as (
        select
            to_date(block_timestamp) as date,
            'avalanche' as chain,
            count(distinct sender) as spot_dau,
            count(distinct sender) as dau,
            sum(trading_volume) as spot_volume,
            sum(trading_fees) as spot_fees,
            sum(trading_fees) as fees,
            sum(gas_cost_native) as gas_cost_native,
            sum(gas_cost_native) as gas_cost
        from {{ ref("fact_pangolin_avalanche_dex_swaps") }}
        group by 1, 2
    ),

    tvl_data as (
        select
            date,
            'avalanche' as chain,
            sum(tvl) as tvl
        from {{ ref("fact_pangolin_avalanche_tvl_by_pool") }}
        group by 1, 2
    )

select
    coalesce(trading_metrics.date, tvl_data.date) as date,
    'pangolin' as artemis_id,
    coalesce(trading_metrics.chain, tvl_data.chain) as chain,
    trading_metrics.spot_dau,
    trading_metrics.dau,
    tvl_data.tvl,
    trading_metrics.spot_volume,
    trading_metrics.gas_cost_native,
    trading_metrics.gas_cost,
    trading_metrics.spot_fees,
    trading_metrics.fees
from trading_metrics
full outer join tvl_data
    on trading_metrics.date = tvl_data.date
    and trading_metrics.chain = tvl_data.chain
where coalesce(trading_metrics.date, tvl_data.date) < to_date(sysdate())
