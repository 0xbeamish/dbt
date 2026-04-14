{{
    config(
        materialized="table",
        snowflake_warehouse="DEVELOPER",
    )
}}
SELECT
    a.ecosystem_name,
    b.id AS ecosystem_id,
    a.repo
FROM {{ source('DEV_ECOSYSTEMS_METADATA', 'DEV_ECOSYSTEMS_METADATA') }} a
LEFT JOIN {{ source('ARTEMIS_REPLICATED_DEVELOPER', 'CORE_ECOSYSTEMS') }} b
    ON a.ecosystem_name = b.ecosystem_name
WHERE
    ARRAY_SIZE(sub_ecosystems) = 0
