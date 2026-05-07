{{
    config(
        materialized="table",
        table_format="iceberg",
        database="ARTEMIS_ICEBERG",
        schema="TRADFI",
        external_volume="ICEBERG_EXTERNAL_VOLUME_INTERNAL",
        alias="ez_tradfi_metrics",
        post_hook = "{{ merge_tags_dict({
            'duckdb': 'true',
            'order_by': 'date'
        }) }}",
        snowflake_warehouse='ICEBERG_SHARING'
    )
}}

SELECT
    * EXCLUDE (date),
    date::TIMESTAMP_NTZ(6) AS date
FROM RESULTS.EZ_METRICS.ez_tradfi_metrics
