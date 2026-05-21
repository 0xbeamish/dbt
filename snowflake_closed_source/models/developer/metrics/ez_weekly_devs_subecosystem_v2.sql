{{
    config(
        materialized="table",
        snowflake_warehouse="DEVELOPER",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}
SELECT
    date,
    ecosystem_id,
    SUM(num_devs) AS val
FROM {{ ref('ez_github_subecosystem_weekly_metrics') }}
GROUP BY
    date,
    ecosystem_id
