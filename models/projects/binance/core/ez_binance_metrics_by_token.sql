{{
    config(
        materialized="table",
        snowflake_warehouse="BINANCE",
        database="binance",
        schema="core",
        alias="ez_metrics_by_token",
        tags=["ez_metrics"],
    )
}}

with open_interest_data as (
    {{ get_cex_futures_oi_metrics_by_token("binance") }}
)
, funding_rates as (
    select date, symbol as token, funding_rate
    from {{ ref('fact_binance_funding_rates') }}
)
select
    date
    , 'binance' as artemis_id
    , market
    , token as token

    -- Usage data
    , open_interest
    , funding_rate
from open_interest_data
left join funding_rates using (date, token)
where true
    and date < to_date(sysdate())
