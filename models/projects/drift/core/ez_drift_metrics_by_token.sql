{{
    config(
        materialized="table",
        snowflake_warehouse="DRIFT",
        database="drift",
        schema="core",
        alias="ez_metrics_by_token",
        tags=["ez_metrics", "ai_agent_enabled"],
    )
}}

with drift_funding as (
    SELECT
        date
        , symbol as token
        , AVG(funding_rate) as funding_rate
        , AVG(open_interest) as open_interest
    FROM {{ ref('fact_drift_funding_rates') }}
    GROUP BY 1,2
)
, date_spine AS (
    {{ custom_date_spine(ctes_list=['drift_funding'], column_name='token') }}
)

SELECT
    date_spine.date
    , date_spine.token
    , drift_funding.funding_rate
    , drift_funding.open_interest
    
FROM date_spine
LEFT JOIN drift_funding
    ON date_spine.date = drift_funding.date
    AND date_spine.token = drift_funding.token
WHERE {{ filter_null_metrics(['drift_funding']) }}