{{
    config(
        materialized='table',
        snowflake_warehouse='BITGET',
        database='BITGET',
        schema='core',
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
        alias='ez_metrics_by_chain'
    )
}}

with price as (
    {{ get_coingecko_metrics("bitget-token") }}
),
revenue_data as (
    select
        date,
        burns_native,
        revenue
    from {{ref("fact_bitget_burns")}}
),
supply_data as (
    select
        date,
        max_supply,
        total_supply,
        issued_supply,
        float_supply,
        cumulative_burn
    from {{ref("fact_bitget_supply")}}
),
date_spine as (
    select distinct ds.date
    from {{ ref("dim_date_spine") }} ds
    where ds.date >= (
        select min(date) from (
            select date from price
            union all
            select date from revenue_data
            union all
            select date from supply_data
        )
    )
    and ds.date > TO_DATE('2024-06-30','YYYY-MM-DD')
    and ds.date < to_date(sysdate())
)
select
    date_spine.date,
    'ethereum' as chain

    -- price data
    , price.price
    , price.market_cap
    , price.fdmc
    , price.token_volume

    --revenue data
    , coalesce(revenue_data.burns_native, 0) as burns_native

    -- supply data
    , supply_data.max_supply as max_supply_native
    , supply_data.total_supply as total_supply_native
    , supply_data.cumulative_burn as total_burned_native
    , supply_data.issued_supply as issued_supply_native
    , supply_data.float_supply as circulating_supply_native

from date_spine
left join price using (date)
left join revenue_data using (date)
left join supply_data using (date)