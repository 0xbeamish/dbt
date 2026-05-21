{{
    config(
        materialized="incremental",
        table_format="iceberg",
        database="ARTEMIS_ICEBERG",
        schema="DEVELOPER",
        external_volume="ICEBERG_EXTERNAL_VOLUME_INTERNAL",
        alias="EZ_GITHUB_DEVELOPER_COMMITS",
        snowflake_warehouse='developer'
    )
}}

SELECT
    *
FROM RESULTS.EZ_METRICS_RAW.EZ_GITHUB_DEVELOPER_COMMITS
WHERE
    1=1
{% if is_incremental() %}
    AND START_OF_WEEK > (SELECT MAX(START_OF_WEEK) FROM {{ this }})
{% endif %}
