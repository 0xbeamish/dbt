{{
    config(
        materialized = 'incremental',
        incremental_strategy = 'merge',
        unique_key = ['date', 'token'],
        snowflake_warehouse = 'HYPERLIQUID',
    )
}}

with base_assets as (
    select distinct(base_asset) as token
    from {{ ref('fact_hyperliquid_trades') }}
    where base_asset like '%USD%'
)

, quote_assets as (
    select distinct(quote_asset) as token
    from {{ ref('fact_hyperliquid_trades') }}
)

, base_asset_volume as (
    select 
        date
        , base_asset as token
        , SUM(size * price) AS volume
    from {{ ref('fact_hyperliquid_trades') }}
    where 1=1 
        and base_asset in (select token from base_assets)
    {% if is_incremental() %}
        and date >= (select max(this.date) from {{ this }} as this)
    {% endif %}
    group by 1, 2
)

, quote_asset_volume as (
    select 
        date
        , quote_asset as token
        , SUM(size * price) AS volume
    from {{ ref('fact_hyperliquid_trades') }}
    where 1=1 
        and quote_asset in (select token from quote_assets)
    {% if is_incremental() %}
        and date >= (select max(this.date) from {{ this }} as this)
    {% endif %}
    group by 1, 2
)

, volume as (
    with unioned as (
        select * from base_asset_volume
        union all
        select * from quote_asset_volume
    )

    select 
        date 
        , token 
        , sum(volume) as volume
    from unioned
    group by 1, 2
)

, dau as (
    with all_addresses as (
        select 
            date
            , base_asset as token
            , from_address as address
        from {{ ref('fact_hyperliquid_trades') }}
        where base_asset in (select token from base_assets)
        {% if is_incremental() %}
            and date >= (select max(this.date) from {{ this }} as this)
        {% endif %}
        union
        select 
            date
            , quote_asset as token
            , from_address as address
        from {{ ref('fact_hyperliquid_trades') }}
        where quote_asset in (select token from quote_assets)
        {% if is_incremental() %}
            and date >= (select max(this.date) from {{ this }} as this)
        {% endif %}
    )
    select 
        date
        , token
        , count(distinct(address)) AS daily_active_addresses
    from all_addresses
    group by 1, 2
)

select 
    d.date 
    , d.token 
    , d.daily_active_addresses 
    , v.volume 
from dau d
left join volume v
    on d.date = v.date
    and LOWER(d.token) = LOWER(v.token)

