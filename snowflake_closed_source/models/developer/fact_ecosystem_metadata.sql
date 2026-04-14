-- Attribute each subecosystem to its parent ecosystem
-- and store a list of the repos for each subecosystem
--
-- This is important because in fact_ecosystem_repos we
-- need to differentiate between repos belonging to the "core" ecosystem
-- from repos belonging to each of its sub_ecosystems
{{
    config(
        materialized="table",
        snowflake_warehouse="DEVELOPER",
    )
}}
SELECT
    a.ecosystem_name,
    b.id AS ecosystem_id,
    a.repo,
    TRANSFORM(a.repo, x -> x:url::STRING) AS flattened_repos,
    a.sub_ecosystems
FROM {{ source('DEV_ECOSYSTEMS_METADATA', 'DEV_ECOSYSTEMS_METADATA') }} a
LEFT JOIN {{ source('ARTEMIS_REPLICATED_DEVELOPER', 'CORE_ECOSYSTEMS') }} b
    ON a.ecosystem_name = b.ecosystem_name
WHERE
    ARRAY_SIZE(sub_ecosystems) > 0
