{{
    config(
        materialized="table",
        snowflake_warehouse="RWA",
    )
}}

with tokenized_stocks as (
    select
        date
        , chain
        , symbol
        , price
        , supply_native_net_change as net_rwa_supply_native_change
        , tvl_net_change as net_rwa_supply_usd_change
        , supply_native as rwa_supply_native
        , tvl as rwa_supply_usd
    from {{ ref("fact_ondo_gm_tvl") }}

    union all
    select
        date
        , chain
        , symbol
        , price
        , supply_native_net_change
        , aum_net_change as net_rwa_supply_usd_change
        , supply_native
        , aum as rwa_supply_usd
    from {{ ref("fact_xstocks_aum") }}

    union all
    select date, chain, symbol, price, supply_native_net_change, tvl_net_change, supply_native, tvl
    from {{ ref("fact_dinari_tvl") }}

    union all
    select date, chain, symbol, price, supply_native_net_change, tvl_net_change, supply_native, tvl
    from {{ ref("fact_swarm_stocks_tvl") }}

    union all
    select date, chain, symbol, price, supply_native_net_change, tvl_net_change, supply_native, tvl
    from {{ ref("fact_wisdomtree_stocks_tvl") }}

    union all
    select date, chain, symbol, price, supply_native_net_change, tvl_net_change, supply_native, tvl
    from {{ ref("fact_remora_tvl") }}

    union all
    select date, chain, symbol, price, supply_native_net_change, tvl_net_change, supply_native, tvl
    from {{ ref("fact_superstate_opening_bell_tvl") }}
)

, chain_metrics as (
    {{
        dbt_utils.union_relations(
            relations=[
                ref("fact_arbitrum_rwa_supply_by_date_and_chain"),
                ref("fact_avalanche_rwa_supply_by_date_and_chain"),
                ref("fact_base_rwa_supply_by_date_and_chain"),
                ref("fact_mantle_rwa_supply_by_date_and_chain"),
                ref("fact_optimism_rwa_supply_by_date_and_chain"),
                ref("fact_polygon_rwa_supply_by_date_and_chain"),
                ref("fact_ethereum_rwa_supply_by_date_and_chain"),
                ref("fact_solana_rwa_supply_by_date_and_chain"),
            ]
        )
    }}
)

, aggregate_rwa_metrics as (
    select
        date
        , chain
        , symbol
        , price
        , net_rwa_supply_native_change
        , net_rwa_supply_usd_change
        , rwa_supply_native
        , rwa_supply_usd
    from chain_metrics
    union all
    select
        date
        , chain
        , symbol
        , price
        , net_rwa_supply_native_change
        , net_rwa_supply_usd_change
        , rwa_supply_native
        , rwa_supply_usd
    from tokenized_stocks
)
    
SELECT
    date
    , chain
    , i.symbol
    , i.issuer_id
    , i.issuer_friendly_name
    , i.product_type
    , price
    , net_rwa_supply_native_change
    , net_rwa_supply_usd_change
    , rwa_supply_native
    , rwa_supply_usd
FROM aggregate_rwa_metrics
left join {{ ref( "dim_rwa_product_issuer_and_type") }} i
    on aggregate_rwa_metrics.symbol = i.symbol