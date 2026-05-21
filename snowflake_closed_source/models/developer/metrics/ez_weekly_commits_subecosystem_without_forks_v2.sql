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
    SUM(num_commits) AS val
FROM {{ ref('ez_github_subecosystem_weekly_metrics_no_forks') }}
GROUP BY
    date,
    ecosystem_id
