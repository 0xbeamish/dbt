{{
    config(
        materialized="table",
        table_format="iceberg",
        database="ARTEMIS_ICEBERG",
        schema="MPP",
        external_volume="ICEBERG_EXTERNAL_VOLUME_INTERNAL",
        alias="EZ_METRICS_BY_PAYMENT_TYPE",
        post_hook = "{{ merge_tags_dict({
            'duckdb': 'true',
            'order_by': 'date, payment_type'
        }) }}"
    )
}}

SELECT
    * EXCLUDE(DATE),
    DATE::TIMESTAMP_NTZ(6) AS DATE
FROM outputs.mpp.ez_mpp_metrics_by_payment_type
