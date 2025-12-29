{{
    config(
        materialized="table",
        table_format="iceberg",
        database="ARTEMIS_ICEBERG",
        schema="X402",
        external_volume="ICEBERG_EXTERNAL_VOLUME_INTERNAL",
        alias="EZ_METRICS_BY_VERSION",
        post_hook = "{{ merge_tags_dict({
            'duckdb': 'true',
            'order_by': 'date, version'
        }) }}"
    )
}}

SELECT
    * EXCLUDE(DATE),
    DATE::TIMESTAMP_NTZ(6) AS DATE
FROM x402.prod_core.ez_metrics_by_version
ORDER BY date desc, version desc

