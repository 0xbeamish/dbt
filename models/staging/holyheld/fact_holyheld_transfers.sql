-- Unions all chain-specific Holyheld transfer models into a single table.
-- Chains: ethereum, polygon, avalanche, optimism, arbitrum, base, bsc, sonic, solana.
-- Note: Gnosis, zkSync, Ink, Berachain, Blast from Dune query omitted (no stablecoin transfer tables available or disabled).
{{
    config(
        materialized="incremental",
        snowflake_warehouse="HOLYHELD",
        incremental_strategy="merge",
        unique_key=["tx_hash", "event_index", "chain"],
    )
}}

with unioned as (
    {{
        dbt_utils.union_relations(
            relations=[
                ref("fact_holyheld_ethereum_transfers"),
                ref("fact_holyheld_polygon_transfers"),
                ref("fact_holyheld_avalanche_transfers"),
                ref("fact_holyheld_optimism_transfers"),
                ref("fact_holyheld_arbitrum_transfers"),
                ref("fact_holyheld_base_transfers"),
                ref("fact_holyheld_bsc_transfers"),
                ref("fact_holyheld_sonic_transfers"),
                ref("fact_holyheld_solana_transfers"),
            ],
            source_column_name=none,
        )
    }}
)

select
    tx_hash,
    event_index,
    date,
    from_address,
    chain,
    token,
    transfer_volume
from unioned
{% if is_incremental() %}
where date >= (select dateadd('day', -3, max(date)) from {{ this }})
{% endif %}
