{{
    config(
        materialized="table",
        table_format="iceberg",
        database="ARTEMIS_ICEBERG",
        schema="STABLECOINS",
        external_volume="ICEBERG_EXTERNAL_VOLUME_INTERNAL",
        alias="agg_daily_stablecoin_breakdown_with_labels_precomputed",
        post_hook = "{{ merge_tags_dict({
            'duckdb': 'true',
            'order_by': 'parent, value',
        }) }}",
        snowflake_warehouse='ICEBERG_SHARING'
    )
}}

select
    * EXCLUDE(path),
    to_json(path) AS path
from {{ source('prod', 'agg_daily_stablecoin_breakdown_with_labels_precomputed') }}
