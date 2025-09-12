{{
    config(
        materialized="table",
        snowflake_warehouse="DRIFT",
        database="drift",
        schema="core",
        alias="ez_metrics_by_token",
        tags=["ez_metrics"],
    )
}}


SELECT
    date
    , symbol as token
    , AVG(funding_rate) as funding_rate
    , AVG(open_interest) as open_interest
    
FROM {{ ref('fact_drift_funding_rates') }}
GROUP BY 1,2