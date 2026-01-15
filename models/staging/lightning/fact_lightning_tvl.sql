{{
    config(
        materialized="table",
        snowflake_warehouse="BTC_TVL_WH",
    )
}}

-- Lightning Network TVL from mempool.space (native scraper with historical backfill)
-- No DeFiLlama dependency - mempool.space provides 3 years of historical data

with
    scraper_data as (
        select
            date_trunc('day', snapshot_timestamp)::date as date,
            tvl_btc,
            row_number() over (
                partition by date_trunc('day', snapshot_timestamp)::date
                order by snapshot_timestamp desc
            ) as rn
        from {{ source('DLT_LIGHTNING_TVL', 'raw_lightning_tvl') }}
    ),

    scraper_latest as (
        select date, tvl_btc
        from scraper_data
        where rn = 1
    ),

    -- BTC prices for converting to USD
    prices as (
        select
            date_trunc('day', timestamp)::date as date,
            avg(price) as price
        from {{ source('DUNE_PRICES', 'hour') }}
        where blockchain = 'bitcoin' and symbol = 'BTC'
        group by 1
    ),

    -- Convert BTC to USD
    tvl_with_usd as (
        select
            s.date,
            s.tvl_btc,
            s.tvl_btc * p.price as tvl
        from scraper_latest s
        left join prices p on s.date = p.date
    )

select
    date,
    tvl
from tvl_with_usd
where date < current_date()
order by date desc
