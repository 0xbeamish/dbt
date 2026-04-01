{{
    config(
        materialized="table",
        snowflake_warehouse="PUMPFUN",
        database="PUMPFUN",
        schema="core",
        alias="ez_metrics_by_bucket",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"]
    )
}}

with pumpfun_data as (
    SELECT
        date,
        bucket,
        token_count
    FROM {{ ref("fact_pumpfun_metrics_by_bucket") }}
)
, date_spine as (
    {{ custom_date_spine(ctes_list=['pumpfun_data'], column_name='bucket') }}
)

SELECT
    date_spine.date,
    date_spine.bucket,
    pumpfun_data.token_count
FROM date_spine
LEFT JOIN pumpfun_data using (date, bucket)
