{{
    config(
        materialized="table"
        , snowflake_warehouse="COMPOUND"
    )
}}

with v2_data as (
    select
        date,
        chain,
        app,
        ctoken_address as market_address,
        underlying_token_address as token_address,
        daily_borrows_usd,
        daily_supply_usd,
        tvl,
        interest_rate_fees,
        reserve_factor_fees,
        borrow_apr,
        supply_apr,
        utilization_rate,
    from {{ ref("fact_compound_v2_lending_ethereum") }}
)
, v3_data as (
    {{
        dbt_utils.union_relations(
            relations=[
                ref("fact_compound_v3_lending_arbitrum"),
                ref("fact_compound_v3_lending_base"),
                ref("fact_compound_v3_lending_ethereum"),
                ref("fact_compound_v3_lending_optimism"),
                ref("fact_compound_v3_lending_polygon"),
            ],
        )
    }}
)
select 
    date,
    chain,
    app,
    market_address,
    token_address,
    daily_borrows_usd,
    daily_supply_usd,
    tvl,
    interest_rate_fees,
    reserve_factor_fees,
    borrow_apr,
    supply_apr,
    utilization_rate
from v2_data
union all
select 
    date,
    chain,
    app,
    market as market_address,
    base_token_address as token_address,
    daily_borrows_usd,
    daily_supply_usd,
    tvl,
    interest_fees_daily_usd as interest_rate_fees,

    -- There are a few cases, particularly shortly after SVB collapse, where supply rates > borrow rates, which meant there was negative revenue
    -- This is a design choice made to ensure revenue is always >=0. This cata is corroborated by BlockAnalitica at https://compound.blockanalitica.com/ethereum/0xc3d688b66703497daa19211eedff47f25384cdc3
    case when interest_rate_spread_revenue > 0 then interest_rate_spread_revenue else 0 end as reserve_factor_fees,

    borrow_apr,
    supply_apr,
    utilization_rate
from v3_data
