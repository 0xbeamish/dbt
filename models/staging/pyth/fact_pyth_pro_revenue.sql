{{
    config(
        materialized="incremental",
        snowflake_warehouse="PYTH",
        unique_key="date",
        incremental_strategy="merge",
    )
}}

{# Douro Labs subscription payments (60% of Pyth Pro revenue) to Pyth DAO Treasury.
   Payments in USDC and PYTH tokens.
   See https://www.pyth.network/blog/introducing-pyth-pro-reinventing-the-market-data-supply-chain
   Start date: 2025-10-01 (first Douro Labs payment observed Dec 2025, conservative buffer). #}

with payments as (
    select
        block_timestamp::date as date,
        sum(case when mint = 'EPjFWdd5AufqSSqeM2qN1xzybapC8G4wEGGkZwyTDt1v' then coalesce(amount, 0) else 0 end) as usdc_amount,
        sum(case when mint = 'HZ1JovNiVvGrGNiiYvEozEVgZ58xaU3RKwX8eACQBCt3' then coalesce(amount, 0) else 0 end) as pyth_amount
    from {{ source('SOLANA_FLIPSIDE', 'fact_transfers') }}
    where lower(tx_from) = lower('2ru31e9g8RF2mSSNgTQ11QMb166NE6LJccmBqGJM8xxy')
      and lower(tx_to) = lower('Gx4MBPb1vqZLJajZmsKLg8fGw9ErhoKsR8LeKcCKFyak')
      and mint in ('EPjFWdd5AufqSSqeM2qN1xzybapC8G4wEGGkZwyTDt1v', 'HZ1JovNiVvGrGNiiYvEozEVgZ58xaU3RKwX8eACQBCt3')
      and block_timestamp::date >= '2025-10-01'
      {% if is_incremental() %}
          and block_timestamp::date >= dateadd(day, -3, (select max(date) from {{ this }}))
      {% endif %}
    group by 1
)
, pyth_prices as (
    {{ get_coingecko_metrics('pyth-network') }}
)

select
    p.date,
    coalesce(p.usdc_amount, 0) as pro_revenue_usdc,
    coalesce(p.pyth_amount, 0) as pro_revenue_pyth_native,
    coalesce(p.usdc_amount, 0) + coalesce(p.pyth_amount, 0) * coalesce(pp.price, 0) as pro_revenue
from payments p
left join pyth_prices pp on p.date = pp.date
