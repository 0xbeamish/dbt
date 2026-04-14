{{
    config(
        materialized="table",
        snowflake_warehouse="DEVELOPER",
        database="DEVELOPER",
        schema="RAW",
    )
}}
SELECT
    date,
    ecosystem_id,
    num_commits AS val
FROM {{ ref('ez_github_ecosystem_weekly_metrics_no_forks') }}
