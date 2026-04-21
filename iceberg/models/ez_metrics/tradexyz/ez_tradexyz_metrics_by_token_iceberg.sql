{{
    config(
        materialized="table",
        table_format="iceberg",
        database="ARTEMIS_ICEBERG",
        schema="TRADEXYZ",
        external_volume="ICEBERG_EXTERNAL_VOLUME_INTERNAL",
        alias="EZ_METRICS_BY_TOKEN",
        post_hook = "{{ merge_tags_dict({
            'duckdb': 'true',
            'order_by': 'date, token'
        }) }}"
    )
}}

SELECT
    * EXCLUDE (DATE)
    , DATE::TIMESTAMP_NTZ(6) AS DATE
FROM TRADEXYZ.PROD_CORE.EZ_METRICS_BY_TOKEN
