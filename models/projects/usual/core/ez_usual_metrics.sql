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
        group="ez_metrics",
        tags=['ez_metrics', 'ai_agent_enabled', 'production']
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with usd0_metrics as (
    {{ get_stablecoin_metrics_by_issuer(('USD0',), 'usual', backfill_date) }}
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
, date_spine as (
    select date
    from {{ ref("dim_date_spine") }}
    where date >= '2024-05-23' AND date < to_date(sysdate())
)

select 
    date_spine.date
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
    , usd0_metrics.stablecoin_total_supply as usd0_tvl
    , usd0pp_metrics.usd0pp_tvl
    , usual_fees.collateral_yield
    , usd0_metrics.stablecoin_total_supply + usd0pp_metrics.usd0pp_tvl as tvl

    -- Fee Data
    , coalesce(usual_fees.usualx_unstake_fees_daily, 0) + coalesce(usual_fees.treasury_fee, 0) + coalesce(usual_burn_mint.burns_native * market_metrics.price, 0) + coalesce(usual_burn_mint.daily_treasury_usualstar * market_metrics.price, 0) + coalesce(usual_burn_mint.daily_treasury_usualx * market_metrics.price, 0) as fees
    , coalesce(usual_fees.collateral_yield * market_metrics.price, 0) + coalesce(usual_fees.treasury_fee, 0) as treasury_fee_allocation
    , coalesce(usual_burn_mint.burns_native * market_metrics.price, 0) as burned_fee_allocation
    , coalesce(usual_fees.usualx_unstake_fees_daily, 0) + coalesce(usual_burn_mint.daily_treasury_usualstar * market_metrics.price, 0) + coalesce(usual_burn_mint.daily_treasury_usualx * market_metrics.price, 0) as staking_fee_allocation

    -- Financial Statement
    , treasury_fee_allocation + burned_fee_allocation as passive_revenue
    , staking_fee_allocation as active_revenue
    , passive_revenue + active_revenue as revenue

    -- Stablecoin Issuer Metrics
    , usd0_metrics.stablecoin_transfer_volume
    , usd0_metrics.stablecoin_txns
    , usd0_metrics.stablecoin_dau
    , usd0_metrics.stablecoin_mau
    , usd0_metrics.artemis_stablecoin_transfer_volume
    , usd0_metrics.artemis_stablecoin_txns
    , usd0_metrics.artemis_stablecoin_dau
    , usd0_metrics.artemis_stablecoin_mau
    , usd0_metrics.p2p_stablecoin_transfer_volume
    , usd0_metrics.p2p_stablecoin_txns
    , usd0_metrics.p2p_stablecoin_dau
    , usd0_metrics.p2p_stablecoin_mau
    , usd0_metrics.stablecoin_tokenholder_count
    , usd0_metrics.p2p_stablecoin_tokenholder_count
    , usd0_metrics.p2p_stablecoin_total_supply
    , usd0_metrics.stablecoin_total_supply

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
from date_spine
left join usd0_metrics using (date)
left join usd0pp_metrics using (date)
left join usual_fees using (date)
left join usual_burn_mint using (date)
left join market_metrics using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())