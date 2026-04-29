{{
    config(
        materialized="table",
        table_format="iceberg",
        database="ARTEMIS_ICEBERG",
        schema="LABELS",
        external_volume="ICEBERG_EXTERNAL_VOLUME_INTERNAL",
        alias="dim_all_addresses_labeled_changelog",
        partition_by=["chain"],
        post_hook = "{{ merge_tags_dict({
            'duckdb': 'true',
            'order_by': 'chain, artemis_application_id, LEFT(address, 3)'
        }) }}",
        snowflake_warehouse='ICEBERG_SHARING'
    )
}}

SELECT
    * EXCLUDE (last_updated),
    last_updated::TIMESTAMP_NTZ(6) AS last_updated
FROM {{ source('prod', 'dim_all_addresses_labeled_changelog') }}