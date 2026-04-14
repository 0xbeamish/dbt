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
    SUM(num_commits) AS val
FROM {{ ref('ez_github_subecosystem_weekly_metrics') }}
GROUP BY
    date,
    ecosystem_id
