{{
    config(
        materialized="table",
        snowflake_warehouse="BYBIT",
        database="bybit",
        schema="core",
        alias="ez_metrics_by_token",
        tags=["ez_metrics"],
    )
}}

with open_interest_data as (
    {{ get_cex_futures_oi_metrics_by_token("bybit") }}
)
,flattened_json AS (
    SELECT
        t.extraction_date as date,
        f.value:exchange::STRING as exchange,
        f.value:symbol::STRING as symbol,
        f.value:rate::FLOAT AS funding_rate
    FROM {{ source("PROD_LANDING", "raw_lighter_funding_rates") }} t,
         LATERAL FLATTEN(input => PARSE_JSON(t.SOURCE_JSON)) f
)
, funding_rates as (
    SELECT
        date::date as date,
        exchange,
        symbol as token,
        AVG(funding_rate) AS funding_rate
    FROM flattened_json
    WHERE exchange = 'bybit'
    GROUP BY 1,2,3
)
select
    date
    , 'bybit' as artemis_id
    , market
    , token as token

    -- Usage data
    , open_interest
    , funding_rate
from open_interest_data
left join funding_rates using (date, token)
where true
    and date < to_date(sysdate())
