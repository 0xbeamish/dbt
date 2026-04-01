{{
    config(
        materialized="table",
        snowflake_warehouse="BYBIT",
        database="bybit",
        schema="core",
        alias="ez_metrics_by_token",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with open_interest_data as (
    {{ get_cex_futures_oi_metrics_by_token("bybit") }}
)
, flattened_json AS (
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
    GROUP BY 1, 2, 3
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
    , 'bybit' as artemis_id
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
