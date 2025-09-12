{{
    config(
        materialized="table",
        snowflake_warehouse="HYPERLIQUID",
        database="hyperliquid",
        schema="core",
        alias="ez_metrics_by_category",
        tags=["ez_metrics"],
    )
}}


SELECT
    date
    , symbol as category
    , AVG(funding_rate) as funding_rate

FROM {{ ref('fact_hyperliquid_funding_rates') }}
GROUP BY 1,2