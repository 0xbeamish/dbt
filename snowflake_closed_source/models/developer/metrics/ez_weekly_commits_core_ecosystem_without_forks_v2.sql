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
    num_commits AS val
FROM {{ ref('ez_github_ecosystem_weekly_metrics_no_forks') }}
