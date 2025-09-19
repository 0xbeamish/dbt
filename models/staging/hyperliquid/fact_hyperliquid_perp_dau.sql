{{ config(materialized="table", snowflake_warehouse="HYPERLIQUID") }}

with
    latest_source_json as (
        select extraction_date, source_url, source_json
        from {{ source("PROD_LANDING", "raw_hyperliquid_unique_traders") }}
        where extraction_date = (select max(extraction_date) from {{ source("PROD_LANDING", "raw_hyperliquid_unique_traders") }})
    )
    , extracted_daily_unique_users_by_coin as (
        select
            date(a.value:time) as date
            , a.value:daily_unique_users::number as daily_unique_users
            , a.value:percentage_of_total_users::float as percentage_of_total_users
            , a.value:daily_unique_users::number / a.value:percentage_of_total_users::float as total_unique_traders
            , a.value:coin::string as token
            , 'stats.hyperliquid.xyz' as source
        from latest_source_json, lateral flatten(input => parse_json(source_json):chart_data) a
    )
    , node_data_per_day as (
        select
            date
            , count(distinct from_address) as total_unique_traders
        from {{ ref("fact_hyperliquid_perp_trades") }}
        where direction in ('Open Short', 'Open Long', 'Close Long', 'Close Short', 'Long > Short', 'Short > Long')
        group by 1
    )
    , node_data_per_coin as (
        select
            date
            , base_asset as token
            , count(distinct from_address) as daily_unique_users
            , max(total_unique_traders) as total_unique_traders
            , (count(distinct from_address)::float / nullif(max(total_unique_traders), 0))                             as percentage_of_total_users
            , 'raw_data' as source
        from {{ ref("fact_hyperliquid_perp_trades") }}
        left join node_data_per_day using (date)
        where direction in ('Open Short', 'Open Long', 'Close Long', 'Close Short', 'Long > Short', 'Short > Long')
        group by 1, 2
    )
    , unioned as (
        select
            date
            , token
            , daily_unique_users
            , percentage_of_total_users
            , total_unique_traders
        from extracted_daily_unique_users_by_coin
        left join node_data_per_coin using (date, token)
    )
    , merged as (
        select
            coalesce(n.date, e.date) as date,
            coalesce(n.token, e.token) as token,
            coalesce(n.daily_unique_users, e.daily_unique_users) as daily_unique_users,
            coalesce(n.percentage_of_total_users, e.percentage_of_total_users) as percentage_of_total_users,
            coalesce(n.total_unique_traders, e.total_unique_traders) as total_unique_traders,
            case when n.date is not null then 'stats.hyperliquid.xyz' else 'raw_data' end as source
        from node_data_per_coin n
        full outer join extracted_daily_unique_users_by_coin e
        on n.date = e.date and n.token = e.token
    )
select
    date
    , token
    , daily_unique_users
    , percentage_of_total_users
    , total_unique_traders
    , 'hyperliquid' as app
    , 'hyperliquid' as chain
    , 'DeFi' as category
    , source
from merged
