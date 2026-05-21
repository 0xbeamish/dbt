{{
    config(
        materialized="incremental",
        table_format="iceberg",
        database="ARTEMIS_ICEBERG",
        schema="DEVELOPER",
        external_volume="ICEBERG_EXTERNAL_VOLUME_INTERNAL",
        alias="EZ_GITHUB_REPOSITORY_ECOSYSTEMS",
        snowflake_warehouse='developer'
    )
}}

SELECT
    * EXCLUDE(LAST_UPDATED),
    LAST_UPDATED::TIMESTAMP_NTZ(6) AS LAST_UPDATED
FROM RESULTS.EZ_METRICS_RAW.EZ_GITHUB_REPOSITORY_ECOSYSTEMS
WHERE
    1=1
{% if is_incremental() %}
    AND LAST_UPDATED::TIMESTAMP_NTZ(6) > (SELECT MAX(LAST_UPDATED) FROM {{ this }})
{% endif %}
