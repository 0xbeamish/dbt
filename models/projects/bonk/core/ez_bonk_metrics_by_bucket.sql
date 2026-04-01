{{
    config(
        materialized="table",
        snowflake_warehouse="BONK",
        database="BONK",
        schema="core",
        alias="ez_metrics_by_bucket",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"]
    )
}}

with bonk_data as (
    SELECT
        date,
        bucket,
        token_count
    FROM {{ ref("fact_bonk_metrics_by_bucket") }}
)
, date_spine as (
    {{ custom_date_spine(ctes_list=['bonk_data'], column_name='bucket') }}
)

SELECT
    date_spine.date,
    date_spine.bucket,
    bonk_data.token_count
FROM date_spine
LEFT JOIN bonk_data using (date, bucket)
