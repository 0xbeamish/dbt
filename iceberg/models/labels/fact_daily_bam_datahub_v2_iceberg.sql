{{
    config(
        materialized="table",
        table_format="iceberg",
        database="ARTEMIS_ICEBERG",
        schema="LABELS",
        external_volume="ICEBERG_EXTERNAL_VOLUME_INTERNAL",
        alias="fact_daily_bam_datahub_v2",
        post_hook = "{{ merge_tags_dict({
            'duckdb': 'true',
            'order_by': 'chain, date'
        }) }}",
        snowflake_warehouse='ICEBERG_SHARING'
    )
}}

SELECT
    * EXCLUDE (date),
    date::TIMESTAMP_NTZ(6) AS date
FROM {{ source('prod', 'fact_daily_bam_datahub_v2') }}