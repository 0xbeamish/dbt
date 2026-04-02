-- Unions all chain-specific Cypher transfer models into a single table.
-- Chains: ethereum, arbitrum, optimism, base, polygon, solana, tron.
{{
    config(
        materialized="incremental",
        snowflake_warehouse="CYPHER",
        incremental_strategy="merge",
        unique_key=["tx_hash", "index", "chain", "token", "from_address", "to_address", "transfer_seq"],
    )
}}

with unioned as (
    {{
        dbt_utils.union_relations(
            relations=[
                ref("fact_cypher_ethereum_transfers"),
                ref("fact_cypher_arbitrum_transfers"),
                ref("fact_cypher_optimism_transfers"),
                ref("fact_cypher_base_transfers"),
                ref("fact_cypher_polygon_transfers"),
                ref("fact_cypher_solana_transfers"),
                ref("fact_cypher_tron_transfers"),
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
