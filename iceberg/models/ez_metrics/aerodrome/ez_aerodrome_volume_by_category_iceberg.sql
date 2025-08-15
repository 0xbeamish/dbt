{{
    config(
        materialized="table",
        table_format="iceberg",
        database="ARTEMIS_ICEBERG",
        schema="AERODROME",
        external_volume="ICEBERG_EXTERNAL_VOLUME_INTERNAL",
        alias="EZ_VOLUME_BY_CATEGORY",
        post_hook = "{{ merge_tags_dict({
            'duckdb': 'true',
            'order_by': 'date, category'
        }) }}"
    )
}}

SELECT
    * EXCLUDE(DATE),
    DATE::TIMESTAMP_NTZ(6) AS DATE
FROM aerodrome.prod_core.ez_aerodrome_volume_by_category