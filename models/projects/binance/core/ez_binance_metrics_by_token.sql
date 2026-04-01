{{
    config(
        materialized="table",
        snowflake_warehouse="BINANCE",
        database="RESULTS",
        schema="EZ_METRICS_BY_DIMENSION",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with open_interest_data as (
    {{ get_cex_futures_oi_metrics_by_token("binance") }}
)
, funding_rates as (
    select date, symbol as token, funding_rate
    from {{ ref('fact_binance_funding_rates') }}
)
, combined_data as (
    select
        open_interest_data.date
        , open_interest_data.market
        , open_interest_data.token
        , open_interest_data.open_interest
        , funding_rates.funding_rate
    from open_interest_data
    left join funding_rates
        on open_interest_data.date = funding_rates.date
        and open_interest_data.token = funding_rates.token
)
, date_spine as (
    select
        d.date
        , dims.market
        , dims.token
    from {{ ref('dim_date_spine') }} d
    cross join (select distinct market, token from combined_data) dims
    where d.date >= (select min(date) from combined_data)
    and d.date < to_date(sysdate())
)

select
    date_spine.date
    , 'binance' as artemis_id
    , date_spine.market
    , date_spine.token

    -- Usage data
    , combined_data.open_interest
    , combined_data.funding_rate
from date_spine
left join combined_data
    on date_spine.date = combined_data.date
    and date_spine.market = combined_data.market
    and date_spine.token = combined_data.token
where {{ filter_null_metrics(['combined_data']) }}
