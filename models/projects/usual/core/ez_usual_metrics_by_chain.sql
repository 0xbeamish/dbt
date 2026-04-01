{{
    config(
        materialized='table',
        snowflake_warehouse='USUAL',
        database='usual',
        schema='core',
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
        alias='ez_metrics_by_chain'
    )
}}

with usd0_metrics as (
    select
        date
        , stablecoin_txns
        , stablecoin_dau
        , stablecoin_total_supply as usd0_tvl
    from {{ ref('ez_usd0_metrics') }}
)

, usd0pp_metrics as (
    select
        date
        , usd0pp_tvl as usd0pp_tvl
    from {{ ref('fact_usd0pp_tvl') }}
)

, usual_fees as (
    select 
        date
        , daily_treasury_revenue as collateral_yield
        , cumulative_treasury_revenue as cumulative_collateral_yield
        , fees 
        , cumulative_fees
        , usualx_unstake_fees_daily
        , treasury_fee
    from {{ ref('fact_usual_fees') }}
) 

, usual_burn_mint as (
    select 
        date
        , coalesce(gross_emissions_native, 0) as gross_emissions_native
        , coalesce(burns_native, 0) as burns_native
        , coalesce(net_supply_change_native, 0) as net_supply_change_native
        , coalesce(circulating_supply_native, 0) as circulating_supply_native
        , daily_treasury
        , daily_treasury_usualstar
        , daily_treasury_usualx
    from {{ ref('fact_usual_burn_mint') }}
)

, market_metrics as (
    ({{ get_coingecko_metrics("usual") }}) 
)

select 
    usd0_metrics.date
    , 'usual' as artemis_id
    , 'ethereum' as chain
   
   -- Standardized Metrics

    -- Usage Data
    , usd0_metrics.stablecoin_txns
    , usd0_metrics.stablecoin_dau
    , usd0_metrics.usd0_tvl
    , usd0pp_metrics.usd0pp_tvl
    , usual_fees.collateral_yield
    , usd0_metrics.usd0_tvl + usd0pp_metrics.usd0pp_tvl as tvl

    -- Fee Data
    , (usual_fees.usualx_unstake_fees_daily) + (usual_fees.treasury_fee) + (usual_burn_mint.burns_native * market_metrics.price) + (usual_burn_mint.daily_treasury_usualstar * market_metrics.price) + (usual_burn_mint.daily_treasury_usualx * market_metrics.price) as fees
    , (usual_fees.collateral_yield * market_metrics.price) + (usual_fees.treasury_fee) as treasury_fee_allocation
    , (usual_burn_mint.burns_native * market_metrics.price) as burned_fee_allocation
    , (usual_fees.usualx_unstake_fees_daily) + (usual_burn_mint.daily_treasury_usualstar * market_metrics.price) + (usual_burn_mint.daily_treasury_usualx * market_metrics.price) as staking_fee_allocation

    -- Financial Statement
    , usual_fees.fees + (usual_fees.collateral_yield * market_metrics.price) + (usual_burn_mint.burns_native * market_metrics.price) as revenue -- revenue is the sum of fees, collateral yield, and burns
    , (usual_fees.collateral_yield * market_metrics.price) as staking_revenue

    -- Treasury Data
    , usual_burn_mint.daily_treasury as treasury

from usd0_metrics 
left join usd0pp_metrics on usd0_metrics.date = usd0pp_metrics.date
left join usual_fees on usd0_metrics.date = usual_fees.date
left join usual_burn_mint on usd0_metrics.date = usual_burn_mint.date
left join market_metrics on usd0_metrics.date = market_metrics.date