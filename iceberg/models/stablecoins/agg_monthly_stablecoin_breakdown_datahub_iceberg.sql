{{
    config(
        materialized="table",
        table_format="iceberg",
        database="ARTEMIS_ICEBERG",
        schema="STABLECOINS",
        external_volume="ICEBERG_EXTERNAL_VOLUME_INTERNAL",
        alias="agg_monthly_stablecoin_breakdown_datahub",
        post_hook = "{{ merge_tags_dict({
            'duckdb': 'true',
            'order_by': '_dbt_source_relation',
        }) }}",
        snowflake_warehouse='ICEBERG_SHARING'
    )
}}

SELECT
    *
FROM {{ source('prod', 'agg_monthly_stablecoin_breakdown_datahub') }}