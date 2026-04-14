{{
    config(
        materialized="table",
        snowflake_warehouse="DEVELOPER",
    )
}}
SELECT DISTINCT
    payload:forkee:full_name::varchar AS forkee_repo,
    repo_name AS forked_repo
FROM {{ ref('raw_github_fork_events') }}
