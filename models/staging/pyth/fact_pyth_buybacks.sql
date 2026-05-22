{{
    config(
        materialized="incremental",
        snowflake_warehouse="PYTH",
        unique_key="date",
        incremental_strategy="merge",
    )
}}

{# PYTH Reserve buyback program (OP-PIP-87/OP-PIP-97, Dec 2025).
   1/3 of DAO treasury deployed monthly for open-market PYTH purchases.
   Monthly reports: https://forum.pyth.network
   Program announcement: https://pyth.network/blog/pyth-reserve #}

with pyth_purchases as (
    select
        block_timestamp::date as date,
        sum(coalesce(amount, 0)) as buybacks_native
    from {{ source('SOLANA_FLIPSIDE', 'fact_transfers') }}
    where lower(tx_to) = lower('GAdn7TZhszf5KTfwNRx3A2nP6KCRFEWucZubgdEqbJA2')
      and mint = 'HZ1JovNiVvGrGNiiYvEozEVgZ58xaU3RKwX8eACQBCt3'
      and block_timestamp::date >= '2025-12-01'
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
    coalesce(p.buybacks_native, 0) as buybacks_native,
    coalesce(p.buybacks_native, 0) * coalesce(pp.price, 0) as buybacks
from pyth_purchases p
left join pyth_prices pp on p.date = pp.date
