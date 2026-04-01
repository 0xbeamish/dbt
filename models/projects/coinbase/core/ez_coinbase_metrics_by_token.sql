{{
    config(
        materialized="table",
        snowflake_warehouse="COINBASE",
        database="coinbase",
        schema="core",
        alias="ez_metrics_by_token",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with open_interest_data as (
    {{ get_cex_futures_oi_metrics_by_token("coinbase") }}
)
, date_spine as (
    select
        d.date
        , dims.market
        , dims.token
    from {{ ref('dim_date_spine') }} d
    cross join (select distinct market, token from open_interest_data) dims
    where d.date >= (select min(date) from open_interest_data)
    and d.date < to_date(sysdate())
)

select
    date_spine.date
    , 'coinbase' as artemis_id
    , date_spine.market
    , date_spine.token

    -- Usage data
    , open_interest_data.open_interest
from date_spine
left join open_interest_data
    on date_spine.date = open_interest_data.date
    and date_spine.market = open_interest_data.market
    and date_spine.token = open_interest_data.token
where {{ filter_null_metrics(['open_interest_data']) }}
