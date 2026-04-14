{{
    config(
        materialized="table",
        snowflake_warehouse="DEVELOPER",
    )
}}
WITH base AS(
    SELECT
        ecosystem_name,
        ecosystem_id,
        subecosystem_name,
        ARRAY_TO_STRING(ARRAY_SLICE(SPLIT(value::VARCHAR, '/'), 3, 5), '/') AS subecosystem_repo_name
    FROM {{ ref('raw_subecosystem_repos') }},
    LATERAL FLATTEN(input => subecosystem_repos)
)
SELECT
    ecosystem_name,
    ecosystem_id,
    subecosystem_name,
    subecosystem_repo_name,
    IFF(b.forkee_repo IS NOT NULL, TRUE, FALSE) AS is_fork
FROM base a
LEFT JOIN {{ ref('raw_forked_repos') }} b
    ON a.subecosystem_repo_name = b.forkee_repo
