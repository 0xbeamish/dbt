{{
    config(
        materialized="table",
        table_format="iceberg",
        database="ARTEMIS_ICEBERG",
        schema="FIGR_HELOC",
        external_volume="ICEBERG_EXTERNAL_VOLUME_INTERNAL",
        alias="EZ_METRICS_BY_PROTOCOL",
        post_hook = "{{ merge_tags_dict({
            'duckdb': 'true',
            'order_by': 'date, protocol'
        }) }}"
    )
}}

SELECT
    * EXCLUDE(DATE),
    DATE::TIMESTAMP_NTZ(6) AS DATE
FROM figr_heloc.prod_core.ez_metrics_by_protocol