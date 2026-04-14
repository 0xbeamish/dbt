{{
    config(
        materialized="table",
        snowflake_warehouse="DEVELOPER",
    )
}}
WITH base AS (
    SELECT
        ecosystem_name,
        ecosystem_id,
        ARRAY_TO_STRING(ARRAY_SLICE(SPLIT(value::VARCHAR, '/'), 3, 5), '/') AS ecosystem_repo_name
    FROM {{ ref('raw_ecosystem_repos') }},
    LATERAL FLATTEN(input => ecosystem_repos)
)
SELECT
    a.ecosystem_name,
    a.ecosystem_id,
    a.ecosystem_repo_name,
    IFF(b.forkee_repo IS NOT NULL, TRUE, FALSE) AS is_fork
FROM base a
LEFT JOIN {{ ref('raw_forked_repos') }} b
    ON a.ecosystem_repo_name = b.forkee_repo
