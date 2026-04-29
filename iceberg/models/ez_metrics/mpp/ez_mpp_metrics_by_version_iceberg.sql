{{
    config(
        materialized="table",
        table_format="iceberg",
        database="ARTEMIS_ICEBERG",
        schema="MPP",
        external_volume="ICEBERG_EXTERNAL_VOLUME_INTERNAL",
        alias="EZ_METRICS_BY_VERSION",
        post_hook = "{{ merge_tags_dict({
            'duckdb': 'true',
            'order_by': 'date, version'
        }) }}",
        snowflake_warehouse='ICEBERG_SHARING'
    )
}}

SELECT
    * EXCLUDE(DATE, CREATED_ON, MODIFIED_ON),
    DATE::TIMESTAMP_NTZ(6) AS DATE,
    CREATED_ON::TIMESTAMP_NTZ(6) AS CREATED_ON,
    MODIFIED_ON::TIMESTAMP_NTZ(6) AS MODIFIED_ON
FROM RESULTS.EZ_METRICS.EZ_MPP_METRICS_BY_VERSION
