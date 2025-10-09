{{ config(
    materialized="incremental", 
    unique_key=["unique_id", "chain"], 
    snowflake_warehouse="STABLECOIN_V2_LG",
    incremental_predicates = [
        "DBT_INTERNAL_DEST.date >= dateadd(day, -5, sysdate())"
    ]
)}}

{% set chain_list = ['arbitrum', 'avalanche', 'base', 'bsc', 'celo', 'ethereum', 'mantle', 'optimism', 'polygon', 'solana', 'sui', 'ton', 'tron', 'sonic', 'kaia', 'aptos', 'ripple', 'stellar', 'sei', 'hyperevm', 'katana', 'linea', 'plasma'] %}


{% set backfill_chain = var("backfill_chain", None) %}

with
    stablecoin_balances as (
        {% if backfill_chain %}
            select 
                date
                , address
                , contract_address
                , symbol
                , stablecoin_supply_native
                , stablecoin_supply
                , chain
                , unique_id
            from {{ ref("fact_" ~ backfill_chain ~ "_stablecoin_balances") }}
        {% else %}
            {% for chain in chain_list %}
            select 
                date
                , address
                , contract_address
                , symbol
                , stablecoin_supply_native
                , stablecoin_supply
                , chain
                , unique_id
            from {{ ref("fact_" ~ chain ~ "_stablecoin_balances") }}
            {% if is_incremental() %}
                where date >= (select DATEADD('day', -3, max(date)) from {{ this }})
            {% endif %}
            {% if not loop.last %} union all {% endif %}
            {% endfor %}
        {% endif %}
    )
select
    date
    , address
    , contract_address
    , symbol
    , stablecoin_supply_native
    , stablecoin_supply
    , chain
    , unique_id
from stablecoin_balances