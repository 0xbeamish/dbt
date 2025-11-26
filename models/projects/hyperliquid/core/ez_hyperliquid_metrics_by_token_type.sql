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
    distinct_tokens as (
        select distinct base_asset as token
        from {{ ref('fact_hyperliquid_trades') }}
    )
    , date_token_spine AS (
        select 
            ds.date 
            , dt.token
        from {{ ref('dim_date_spine') }} ds
        cross join distinct_tokens dt 
        where ds.date >= '2023-06-13'
        and ds.date < to_date(sysdate())
        order by 1
    )
    , perp_volume_data as (
        select date, trading_volume as perp_volume, token
        from {{ ref("fact_hyperliquid_perp_volume") }}
    )
    , open_interest_data as (
        select date, open_interest, token
        from {{ ref("fact_hyperliquid_open_interest") }}
    )
    , daily_transactions_data as (
        select date, trades, token
        from {{ ref("fact_hyperliquid_daily_transactions") }}
    )
    , perp_dau_data as (
        select date, total_unique_traders, token
        from {{ ref("fact_hyperliquid_perp_dau") }}
    )
    , liquidation_data as (
        select date, token, liquidation
        from {{ ref("fact_hyperliquid_liquidation") }}
    )
    , volume_by_base_asset_and_trade_type as (
        select date, token, trade_type, volume
        from {{ ref('fact_hyperliquid_volume_by_base_asset_and_trade_type' )}}
    )
    , oi_and_funding_custom_dexs as (
        select date, symbol as token, open_interest as custom_dex_open_interest, funding_rate
        from {{ ref('fact_hyperliquid_oi_and_funding_custom_dexs' )}}
    )
    , combined_data as (
        select
            ds.date
            , case when 
                ds.token in ('USOL', 'UPUMP', 'UXPL', 'UFART', 'UBTC', 'UETH', 'UBONK') 
                then substr(ds.token, 2)  -- removes the first char ("U")
                else ds.token
            end as token
            , volume as spot_volume
            , perp_volume
            , open_interest
            , trades
            , total_unique_traders
            , liquidation
            , custom_dex_open_interest
        from date_token_spine ds
        left join open_interest_data using (date, token)
        left join daily_transactions_data using (date, token)
        left join perp_dau_data using (date, token)
        left join perp_volume_data using (date, token)
        left join liquidation_data using (date, token)
        left join oi_and_funding_custom_dexs using (date, token)
        left join volume_by_base_asset_and_trade_type sv
            on ds.date = sv.date
            and ds.token = sv.token
            and sv.trade_type = 'spot'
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
                when token ilike '%xyz%' or token ilike '%flx%' or token ilike '%vntl%' then 'Equities'
                else 'Others'
            end as token_grouped
        from (select distinct token from combined_data)
    )
    , combined_data_by_token_group as (
        select
            date
            , coalesce(token_grouped, 'Others') as token_type
            , sum(spot_volume) as spot_volume
            , sum(perp_volume) as perp_volume
            , sum(open_interest) as open_interest
            , sum(trades) as perp_txns
            , max(total_unique_traders) as perp_dau
            , sum(liquidation) as liquidation
            , sum(custom_dex_open_interest) as hip3_open_interest
        from combined_data
        left join token_groups using (token)
        group by date, token_type
    )

select
    date
    , token_type
    , spot_volume
    , perp_volume
    , coalesce(open_interest, hip3_open_interest) as open_interest
    , perp_txns
    , perp_dau
    , liquidation as perp_liquidation
from combined_data_by_token_group
order by date, token_type
