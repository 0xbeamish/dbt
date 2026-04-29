-- Hardcoded FQN required: iceberg project cannot ref() parent project models.
{{
    config(
        materialized="table",
        table_format="iceberg",
        database="ARTEMIS_ICEBERG",
        schema="SOLAYER",
        external_volume="ICEBERG_EXTERNAL_VOLUME_INTERNAL",
        alias="EZ_METRICS_BY_TOKEN",
        post_hook = "{{ merge_tags_dict({
            'duckdb': 'true',
            'order_by': 'date, token'
        }) }}",
        snowflake_warehouse='ICEBERG_SHARING'
    )
}}

SELECT
    * EXCLUDE(DATE, CREATED_ON, MODIFIED_ON),
    DATE::TIMESTAMP_NTZ(6) AS DATE,
    CREATED_ON::TIMESTAMP_NTZ(6) AS CREATED_ON,
    MODIFIED_ON::TIMESTAMP_NTZ(6) AS MODIFIED_ON
FROM RESULTS.EZ_METRICS_BY_DIMENSION.EZ_SOLAYER_METRICS_BY_TOKEN
