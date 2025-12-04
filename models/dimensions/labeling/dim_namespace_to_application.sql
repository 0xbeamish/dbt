{{ config(
    materialized="incremental",
    unique_key="namespace",
    snowflake_warehouse="LABELING"
) }}

WITH namespace_df AS (
    SELECT DISTINCT 
        namespace
        ,PC_DBT_DB.PROD.CLEAN_NAMESPACE(namespace) AS namespace_cleaned
    FROM {{ ref("dim_all_addresses_gold") }}
    WHERE namespace IS NOT NULL AND namespace != ''
    {% if is_incremental() %}
        -- Only process new namespaces on incremental runs
        AND namespace NOT IN (SELECT namespace FROM {{ this }})
    {% endif %}
)

SELECT
    t1.namespace
    ,COALESCE(t2.ARTEMIS_APPLICATION_ID,t3.artemis_application_id) artemis_application_id
FROM namespace_df t1
    LEFT JOIN (
        SELECT DISTINCT 
            PC_DBT_DB.PROD.CLEAN_NAMESPACE(namespace) AS namespace_cleaned
            ,artemis_application_id 
        -- Using {{ this }} to reference the current model, avoiding circular dependency
        FROM {% if is_incremental() %}{{ this }}{% else %}(SELECT NULL AS namespace, NULL AS artemis_application_id WHERE 1=0){% endif %}
        WHERE artemis_application_id IS NOT NULL
            -- BANDAID SOLUTION - TODO: Fix typo from app table
            AND artemis_application_id != 'zkysnc'
    ) t2 ON t1.namespace_cleaned = t2.namespace_cleaned and t1.namespace_cleaned != ''
    LEFT JOIN {{ ref("dim_all_apps_gold") }} t3 
        ON t1.namespace_cleaned = PC_DBT_DB.PROD.clean_namespace(t3.artemis_application_id) 
