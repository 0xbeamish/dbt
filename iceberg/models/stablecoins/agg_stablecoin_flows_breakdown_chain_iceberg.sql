{{
    config(
        materialized="table",
        table_format="iceberg",
        database="ARTEMIS_ICEBERG",
        schema="STABLECOINS",
        external_volume="ICEBERG_EXTERNAL_VOLUME_INTERNAL",
        alias="agg_stablecoin_flows_breakdown_chain",
        post_hook = "{{ merge_tags_dict({
            'duckdb': 'true',
            'order_by': 'chain',
        }) }}",
        snowflake_warehouse='ICEBERG_SHARING'
    )
}}

select
    *
from {{ source('prod', 'agg_stablecoin_flows_breakdown_chain') }}
    