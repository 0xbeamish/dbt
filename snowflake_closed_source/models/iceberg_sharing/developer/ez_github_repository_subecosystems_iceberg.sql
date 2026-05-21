{{
    config(
        materialized="table",
        table_format="iceberg",
        database="ARTEMIS_ICEBERG",
        schema="DEVELOPER",
        external_volume="ICEBERG_EXTERNAL_VOLUME_INTERNAL",
        alias="EZ_GITHUB_REPOSITORY_SUBECOSYSTEMS",
        snowflake_warehouse='developer'
    )
}}

-- Making this model a table because there is no timestamp to key upon
SELECT
    *
FROM RESULTS.EZ_METRICS_RAW.EZ_GITHUB_REPOSITORY_SUBECOSYSTEMS
