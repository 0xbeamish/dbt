-- Unions all chain-specific Exa App transfer models into a single table.
-- Chains: optimism, base.
{{
    config(
        materialized="incremental",
        snowflake_warehouse="EXA_APP",
        incremental_strategy="merge",
        unique_key=["tx_hash", "index", "chain"],
    )
}}

with unioned as (
    {{
        dbt_utils.union_relations(
            relations=[
                ref("fact_exa_app_optimism_transfers"),
                ref("fact_exa_app_base_transfers"),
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
