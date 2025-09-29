{{
    config(
        materialized='incremental',
        snowflake_warehouse='USUAL',
        database='usual',
        schema='core',
        alias='ez_metrics',
        incremental_strategy='merge',
        unique_key='date',
        on_schema_change='append_new_columns',
        merge_update_columns=var('backfill_columns', []),
        merge_exclude_columns=['created_on'] if not var('backfill_columns', []) else none,
        full_refresh=var("full_refresh", false),
        tags=['ez_metrics']
    )
}}

{% set backfill_date = var("backfill_date", None) %}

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

    -- Standardized Metrics

    -- Market Data
    , market_metrics.price
    , market_metrics.token_volume
    , market_metrics.market_cap
    , market_metrics.fdmc

    -- Usage Data
    , usd0_metrics.stablecoin_dau as dau
    , usd0_metrics.stablecoin_txns as txns
    , usd0_metrics.usd0_tvl
    , usd0pp_metrics.usd0pp_tvl
    , usual_fees.collateral_yield
    , usd0_metrics.usd0_tvl + usd0pp_metrics.usd0pp_tvl as tvl

    -- Fee Data
    , coalesce(usual_fees.usualx_unstake_fees_daily, 0) + coalesce(usual_fees.treasury_fee, 0) + coalesce(usual_burn_mint.burns_native * market_metrics.price, 0) + coalesce(usual_burn_mint.daily_treasury_usualstar * market_metrics.price, 0) + coalesce(usual_burn_mint.daily_treasury_usualx * market_metrics.price, 0) as fees
    , coalesce(usual_fees.collateral_yield * market_metrics.price, 0) + coalesce(usual_fees.treasury_fee, 0) as treasury_fee_allocation
    , coalesce(usual_burn_mint.burns_native * market_metrics.price, 0) as burned_fee_allocation
    , coalesce(usual_fees.usualx_unstake_fees_daily, 0) + coalesce(usual_burn_mint.daily_treasury_usualstar * market_metrics.price, 0) + coalesce(usual_burn_mint.daily_treasury_usualx * market_metrics.price, 0) as staking_fee_allocation

    -- Financial Statement
    , treasury_fee_allocation + burned_fee_allocation as passive_revenue
    , staking_fee_allocation as active_revenue
    , passive_revenue + active_revenue as revenue

    -- Stablecoin Data
    , usd0_metrics.stablecoin_txns
    , usd0_metrics.stablecoin_dau

    -- Supply Data
    , usual_burn_mint.gross_emissions_native
    , usual_burn_mint.burns_native
    , usual_burn_mint.circulating_supply_native

    -- Token Turnover/Other Data
    , market_metrics.token_turnover_circulating
    , market_metrics.token_turnover_fdv

    -- Treasury Data
    , usual_burn_mint.daily_treasury as treasury

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from usd0_metrics 
left join usd0pp_metrics using (date)
left join usual_fees using (date)
left join usual_burn_mint using (date)
left join market_metrics using (date)
where true
{{ ez_metrics_incremental('usd0_metrics.date', backfill_date) }}
and usd0_metrics.date < to_date(sysdate())