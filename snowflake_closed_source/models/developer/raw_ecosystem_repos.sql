-- Store a list of repos for each subecosystem
--
-- This is important because we need to differentiate
-- between repos belonging to the "core" ecosystem
-- from repos belonging to each of its sub_ecosystems
{{
    config(
        materialized="table",
        snowflake_warehouse="DEVELOPER",
    )
}}
SELECT
    a.ecosystem_name,
    a.ecosystem_id,
    a.flattened_repos AS total_repos,
    ARRAY_SIZE(a.flattened_repos) AS total_repo_count,
    ARRAY_EXCEPT(a.flattened_repos,  ARRAY_UNION_AGG(b.subecosystem_repos)) AS ecosystem_repos,
    ARRAY_SIZE(ARRAY_EXCEPT(a.flattened_repos,  ARRAY_UNION_AGG(b.subecosystem_repos))) AS ecosystem_repo_count
FROM {{ ref('fact_ecosystem_metadata') }} a
INNER JOIN {{ ref('raw_subecosystem_repos') }} b
    ON a.ecosystem_id = b.ecosystem_id
GROUP
    BY 1, 2, 3
