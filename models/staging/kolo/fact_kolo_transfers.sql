{{
    config(
        materialized="incremental",
        snowflake_warehouse="KOLO",
        incremental_strategy="merge",
        unique_key=["tx_hash", "index", "chain"],
    )
}}

with unioned as (
    {{
        dbt_utils.union_relations(
            relations=[
                ref("fact_kolo_ethereum_transfers"),
                ref("fact_kolo_base_transfers"),
                ref("fact_kolo_polygon_transfers"),
                ref("fact_kolo_optimism_transfers"),
                ref("fact_kolo_arbitrum_transfers"),
            ],
            source_column_name=none,
        )
    }}
)

select *
from unioned
{% if is_incremental() %}
where date >= (select dateadd('day', -3, max(date)) from {{ this }})
{% endif %}
