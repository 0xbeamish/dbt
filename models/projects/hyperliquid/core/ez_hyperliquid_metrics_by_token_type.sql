{{
    config(
        materialized="table",
        snowflake_warehouse="HYPERLIQUID",
        database="hyperliquid",
        schema="core",
        alias="ez_metrics_by_token_type",
        tags=["ez_metrics"],
    )
}}

with
    perp_volume_data as (
        select date, trading_volume as perp_volume, token
        from {{ ref("fact_hyperliquid_trading_volume") }}
    )
    , open_interest_data as (
        select date, open_interest, token
        from {{ ref("fact_hyperliquid_open_interest") }}
    )
    , daily_transactions_data as (
        select date, trades, token
        from {{ ref("fact_hyperliquid_daily_transactions") }}
    )
    , unique_traders_data as (
        select date, total_unique_traders, token
        from {{ ref("fact_hyperliquid_unique_traders") }}
    )
    , combined_data as (
        select
            date
            , token
            , perp_volume
            , open_interest
            , trades
            , total_unique_traders
        from perp_volume_data
        left join open_interest_data using (date, token)
        left join daily_transactions_data using (date, token)
        left join unique_traders_data using (date, token)
    )
    , token_groups as (
        select
            token,
            case 
                when token in ('ETH','BTC','SOL','HYPE') then token
                when token in (
                    'DOGE','FARTCOIN','kPEPE','kSHIB','kBONK','CHILLGUY','WIF','kFLOKI','kDOGS','PURR',
                    'TRUMP','MELANIA','PENGU','GOAT','VINE','BOME','HMSTR','GRIFFAIN','ANIME','BERA',
                    'POPCAT','MEME','MEW','TURBO'
                ) then 'Memecoins'
                else 'Others'
            end as token_grouped
        from (select distinct token from combined_data)
    )
    , combined_data_by_token_group as (
        select
            date
            , coalesce(token_grouped, 'Others') as token
            , sum(perp_volume) as perp_volume
            , sum(open_interest) as open_interest
            , sum(trades) as perp_txns
            , max(total_unique_traders) as perp_dau
        from combined_data
        left join token_groups using (token)
        group by date, token_grouped
    )

select
    date
    , token
    , perp_volume
    , open_interest
    , perp_txns
    , perp_dau
from combined_data_by_token_group
order by date, token
