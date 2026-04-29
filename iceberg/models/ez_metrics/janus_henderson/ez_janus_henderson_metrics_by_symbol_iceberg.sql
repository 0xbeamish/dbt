{{
    config(
        materialized="table",
        table_format="iceberg",
        database="ARTEMIS_ICEBERG",
        schema="JANUS_HENDERSON",
        external_volume="ICEBERG_EXTERNAL_VOLUME_INTERNAL",
        alias="EZ_METRICS_BY_SYMBOL",
        post_hook = "{{ merge_tags_dict({
            'duckdb': 'true',
            'order_by': 'date, symbol'
        }) }}",
        snowflake_warehouse='ICEBERG_SHARING'
    )
}}

SELECT
    * EXCLUDE(DATE),
    DATE::TIMESTAMP_NTZ(6) AS DATE
FROM RESULTS.EZ_METRICS_BY_DIMENSION.ez_janus_henderson_metrics_by_symbol
