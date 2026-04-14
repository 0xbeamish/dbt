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
WITH ecosystems AS (
    SELECT
        *
    FROM {{ ref('fact_ecosystem_metadata') }}
), subecosystems AS (
    SELECT
        *
    FROM {{ ref('fact_subecosystem_metadata') }}
), flattened AS (
    SELECT
        f.ecosystem_name,
        f.ecosystem_id,
        value::varchar as subecosystem_name
    FROM ecosystems f,
    LATERAL FLATTEN(input => sub_ecosystems)
)
SELECT
    a.*,
    TRANSFORM(b.repo, x -> x:url::STRING) AS subecosystem_repos
FROM flattened a
LEFT JOIN subecosystems b
ON a.subecosystem_name = b.ecosystem_name
