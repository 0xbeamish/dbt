-- This test fails if multiple artemis_application_ids clean to the same namespace.
-- Such collisions cause fan-out duplicates in dim_namespace_to_application.
--
-- To fix a collision: consolidate the duplicate app IDs in either the seed file
-- (seeds/all_apps_2025_05_07_seed.csv) or the frontend applications table.

SELECT
    PC_DBT_DB.PROD.clean_namespace(artemis_application_id) AS cleaned_namespace,
    ARRAY_AGG(artemis_application_id) AS colliding_app_ids,
    COUNT(*) AS collision_count
FROM {{ ref("dim_all_apps_gold") }}
GROUP BY cleaned_namespace
HAVING COUNT(*) > 1
