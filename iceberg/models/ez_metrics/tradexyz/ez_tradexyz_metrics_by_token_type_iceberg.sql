{{
    config(
        materialized="table",
        table_format="iceberg",
        database="ARTEMIS_ICEBERG",
        schema="TRADEXYZ",
        external_volume="ICEBERG_EXTERNAL_VOLUME_INTERNAL",
        alias="ez_tradexyz_metrics_by_token_type",
        post_hook = "{{ merge_tags_dict({
            'duckdb': 'true',
            'order_by': 'date, token_type'
        }) }}",
        snowflake_warehouse='ICEBERG_SHARING'
    )
}}

SELECT
    * EXCLUDE (date),
    date::TIMESTAMP_NTZ(6) AS date
FROM RESULTS.EZ_METRICS_BY_DIMENSION.ez_tradexyz_metrics_by_token_type
