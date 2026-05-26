{{
    config(
        materialized="table",
        table_format="iceberg",
        database="ARTEMIS_ICEBERG",
        schema="TRON",
        external_volume="ICEBERG_EXTERNAL_VOLUME_INTERNAL",
        alias="EZ_METRICS_BY_USER_CATEGORY",
        post_hook = "{{ merge_tags_dict({
            'duckdb': 'true',
            'order_by': 'date, user_category'
        }) }}",
        snowflake_warehouse='ICEBERG_SHARING'
    )
}}

SELECT
    * EXCLUDE(DATE),
    DATE::TIMESTAMP_NTZ(6) AS DATE
FROM RESULTS.EZ_METRICS_BY_DIMENSION.ez_tron_metrics_by_user_category