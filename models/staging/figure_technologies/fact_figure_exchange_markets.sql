{{
    config(
        materialized="table",
        snowflake_warehouse="FIGURE_TECHNOLOGIES"
    )
}}

with market_snapshots as (
    select
        snapshot_hour::date as date
        , snapshot_hour
        , symbol
        , best_bid
        , best_ask
        , volume24h
        , trade_count24h
    from {{ source('dlt_landing_figure_exchange_markets', 'raw_figure_exchange_markets') }}
)

, latest_snapshot_per_day as (
    select
        date
        , symbol
        , max(snapshot_hour) as latest_snapshot_hour
    from market_snapshots
    group by date, symbol
)

, eod_metrics as (
    select
        ms.date
        , ms.symbol
        , ms.best_bid
        , ms.best_ask
        , ms.volume24h
        , ms.trade_count24h
    from market_snapshots ms
    inner join latest_snapshot_per_day ls
        on ms.date = ls.date
        and ms.symbol = ls.symbol
        and ms.snapshot_hour = ls.latest_snapshot_hour
)

select
    date
    , count(distinct symbol) as total_markets_count
    , count(distinct
        case
            when best_bid is not null and best_ask is not null
            then symbol
        end
    ) as markets_with_quotes_count
    -- Rolling 24h metrics from end-of-day snapshot (only markets with active quotes)
    , sum(
        case
            when best_bid is not null and best_ask is not null
            then volume24h
            else 0
        end
    ) as total_volume24h
    , sum(
        case
            when best_bid is not null and best_ask is not null
            then trade_count24h
            else 0
        end
    ) as total_trade_count24h
from eod_metrics
where date is not null
group by date
order by date
