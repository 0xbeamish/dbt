-- Unions all chain-specific Tria transfer models into a single table.
-- Chains: polygon, base, arbitrum, optimism, solana.
{{
    config(
        materialized="incremental",
        snowflake_warehouse="TRIA",
        incremental_strategy="merge",
        unique_key=["tx_hash", "index", "chain", "token"],
    )
}}

with unioned as (
    {{
        dbt_utils.union_relations(
            relations=[
                ref("fact_tria_polygon_transfers"),
                ref("fact_tria_base_transfers"),
                ref("fact_tria_arbitrum_transfers"),
                ref("fact_tria_optimism_transfers"),
                ref("fact_tria_solana_transfers"),
            ],
            source_column_name=none,
        )
    }}
)

select
    tx_hash,
    index,
    date,
    from_address,
    chain,
    token,
    transfer_volume
from unioned
{% if is_incremental() %}
where date >= (select dateadd('day', -3, max(date)) from {{ this }})
{% endif %}
