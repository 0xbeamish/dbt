
{{
    config(
        materialized='table',
        snowflake_warehouse='MEDIUM',
        database='METEORA',
        schema='core',
        alias='ez_metrics_by_chain',
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
 }}

with dlmm_metrics as (
    select
        date,
        dlmm_spot_fees,
        tvl,
        unique_traders,
        number_of_swaps,
        trading_volume
    from {{ref('fact_meteora_dlmm_metrics')}}
)
, amm_metrics as (
    select
        date,
        fees,
        unique_traders,
        number_of_swaps,
        trading_volume,
    from {{ ref('fact_meteora_amm_metrics') }}
)
, spot_metrics as (
    select
        date,
        unique_traders,
        number_of_swaps,
        trading_volume
    from {{ ref('fact_meteora_spot_swap_metrics') }}
)
, date_spine as (
    select date_spine.date
    from {{ ref('dim_date_spine') }} date_spine
    where date_spine.date between '2023-10-01' and to_date(sysdate())
)

select
    date_spine.date
    , 'meteora' as artemis_id
    , 'solana' as chain

    -- Standardized Metrics
    -- Usage Metrics
    , dlmm_metrics.unique_traders as dlmm_spot_dau
    , amm_metrics.unique_traders as amm_spot_dau
    , spot_metrics.unique_traders as spot_dau
    , spot_metrics.unique_traders as dau
    
    , dlmm_metrics.number_of_swaps as dlmm_spot_txns
    , amm_metrics.number_of_swaps as amm_spot_txns
    , spot_metrics.number_of_swaps as spot_txns
    , spot_metrics.number_of_swaps as txns
    
    , dlmm_metrics.trading_volume as dlmm_spot_volume
    , amm_metrics.trading_volume as amm_spot_volume
    , coalesce(dlmm_metrics.trading_volume, 0) + coalesce(amm_metrics.trading_volume, 0) as spot_volume
    
    , dlmm_metrics.tvl as dlmm_tvl
    , dlmm_metrics.tvl as tvl

    -- Fee Metrics
    , amm_metrics.fees as amm_spot_fees
    , dlmm_metrics.dlmm_spot_fees as dlmm_spot_fees
    , coalesce(amm_metrics.fees, 0) + coalesce(dlmm_metrics.dlmm_spot_fees, 0) as spot_fees
    , coalesce(amm_metrics.fees, 0) + coalesce(dlmm_metrics.dlmm_spot_fees, 0) as fees
    , (coalesce(dlmm_metrics.dlmm_spot_fees, 0) * .05) + coalesce(amm_metrics.fees, 0) * .20 as treasury_fee_allocation
    , (coalesce(dlmm_metrics.dlmm_spot_fees, 0) * .95) + coalesce(amm_metrics.fees, 0) * .80 as service_fee_allocation

from date_spine
left join dlmm_metrics using(date)
left join amm_metrics using(date)
left join spot_metrics using(date)
where date < to_date(sysdate())