{{
    config(
        materialized="table",
        snowflake_warehouse="BTC_TVL_WH",
    )
}}

-- Cutover date: when we switched from DeFiLlama to native scrapers
{% set cutover_date = '2026-01-14' %}

-- DeFiLlama Protocol ID: 5541 (https://defillama.com/protocol/b14g)

with
    -- Historical data from DeFiLlama (before cutover)
    defillama_historical as (
        select
            date,
            tvl
        from {{ ref('fact_defillama_protocol_tvls') }}
        where
            defillama_protocol_id = '5541'
            and date < '{{ cutover_date }}'
    ),

    -- Going-forward data from native Modal scraper
    scraper_data as (
        select
            date_trunc('day', snapshot_timestamp)::date as date,
            tvl_btc,
            row_number() over (
                partition by date_trunc('day', snapshot_timestamp)::date
                order by snapshot_timestamp desc
            ) as rn
        from {{ source('DLT_B14G_TVL', 'raw_b14g_tvl') }}
        where date_trunc('day', snapshot_timestamp)::date >= '{{ cutover_date }}'
    ),

    scraper_latest as (
        select date, tvl_btc
        from scraper_data
        where rn = 1
    ),

    -- BTC prices for converting scraper data to USD
    prices as (
        select
            date_trunc('day', timestamp)::date as date,
            avg(price) as price
        from {{ source('DUNE_PRICES', 'hour') }}
        where blockchain = 'bitcoin' and symbol = 'BTC'
        group by 1
    ),

    -- Convert scraper BTC to USD
    scraper_with_usd as (
        select
            s.date,
            s.tvl_btc,
            s.tvl_btc * p.price as tvl
        from scraper_latest s
        left join prices p on s.date = p.date
    ),

    -- Union historical + going-forward
    combined as (
        select date, tvl from defillama_historical
        union all
        select date, tvl from scraper_with_usd
    )

select
    date,
    tvl
from combined
where date < current_date()
order by date desc
