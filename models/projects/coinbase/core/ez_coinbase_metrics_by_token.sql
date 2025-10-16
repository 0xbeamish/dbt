{{
    config(
        materialized="table",
        snowflake_warehouse="COINBASE",
        database="coinbase",
        schema="core",
        alias="ez_metrics_by_token",
        tags=["ez_metrics"],
    )
}}

with open_interest_data as (
    {{ get_cex_futures_oi_metrics_by_token("coinbase") }}
)
select
    date
    , 'coinbase' as artemis_id
    , market
    , token as token

    -- Usage data
    , open_interest
from open_interest_data
where true
    and date < to_date(sysdate())
