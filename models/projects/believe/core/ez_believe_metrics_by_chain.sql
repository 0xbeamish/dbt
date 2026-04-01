{{
    config(
        materialized="table",
        snowflake_warehouse="BELIEVE",
        database="believe",
        schema="core",
        alias="ez_metrics_by_chain",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with
    believe_swap_trades as (
        select
            date(block_timestamp) as date
            , sum(amount_usd) as trading_volume
            , count(distinct tx_id) as txns
            , count(distinct trader) as unique_traders
        from {{ ref('fact_believe_trades') }}
        group by 1
    ),
    believe_coins_minted as (
        select
            date(block_timestamp) as date
            , count(distinct coins_minted_address) as coins_minted
        from {{ ref('fact_believe_coins_minted') }}
        group by 1
    ),
    believe_fees as (
        select
            date
            , sum(amount_native) as fees_native
            , sum(amount_usd) as fees
        from {{ ref('fact_believe_fees') }}
        group by 1
    ),
    market_metrics as (
        {{  get_coingecko_metrics('ben-pasternak')  }}
    ),
    date_spine as (
        select distinct ds.date
        from {{ ref("dim_date_spine") }} ds
        where ds.date >= (
            select min(date) from (
                select date from believe_swap_trades
                union all
                select date from believe_coins_minted
                union all
                select date from believe_fees
                union all
                select date from market_metrics
            )
        )
        and ds.date < to_date(sysdate())
    )
select
    date_spine.date
    , 'solana' as chain

    -- Standardized Metrics

    -- Market Metrics
    , market_metrics.price
    , market_metrics.market_cap
    , market_metrics.fdmc
    , market_metrics.token_volume
    , market_metrics.token_turnover_circulating
    , market_metrics.token_turnover_fdv

    -- Usage Metrics
    , believe_swap_trades.trading_volume as launchpad_volumes
    , believe_swap_trades.txns as launchpad_txns
    , believe_swap_trades.unique_traders as launchpad_dau
    , believe_coins_minted.coins_minted
    , believe_fees.fees
    , believe_fees.fees_native
    , believe_fees.fees * 0.5 as foundation_fee_allocation
    , believe_fees.fees * 0.5 as service_fee_allocation

from date_spine
left join believe_swap_trades using (date)
left join believe_coins_minted using (date)
left join market_metrics using (date)
left join believe_fees using (date)
