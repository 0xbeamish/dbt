{{
    config(
        materialized="incremental",
        unique_key=["transaction_hash", "event_index", "action"],
        incremental_strategy="merge",
        snowflake_warehouse="MORPHO",
    )
}}

with agg as (
    {{
        dbt_utils.union_relations(
            relations=[
                ref("fact_morpho_base_events_agg"),
                ref("fact_morpho_ethereum_events_agg"),
                ref("fact_morpho_katana_events_agg"),
                ref("fact_morpho_optimism_events_agg"),
                ref("fact_morpho_unichain_events_agg"),
                ref("fact_morpho_hyperevm_events_agg"),
                ref("fact_morpho_polygon_events_agg"),
                ref("fact_morpho_arbitrum_events_agg"),
                ref("fact_morpho_plasma_events_agg"),
                ref("fact_morpho_plume_events_agg"),
                ref("fact_morpho_worldchain_events_agg"),
                ref("fact_morpho_monad_events_agg"),
            ]
        )
    }}
)

select
    block_timestamp,
    transaction_hash,
    event_index,
    chain,
    id,
    usr,
    borrow_amount_usd,
    supply_amount_usd,
    collat_amount_usd,
    borrow_amount,
    supply_amount,
    collat_amount,
    action,
    collateral_symbol,
    collateral_token,
    loan_symbol,
    loan_token,
    lltv,
    market_name
from agg

