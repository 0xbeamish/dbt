{{
    config(
        materialized="incremental",
        snowflake_warehouse="PYTH",
        unique_key="date",
        incremental_strategy="merge",
    )
}}

{# Express Relay MEV auction fees (SOL + USDC). See https://docs.pyth.network/express-relay
   Start date: 2025-07-01 (first Express Relay fee observed Jul 9, 2025). #}

with fees as (
    select
        block_timestamp::date as date,
        sum(case when mint = 'So11111111111111111111111111111111111111112' then coalesce(amount, 0) else 0 end) as sol_amount,
        sum(case when mint = 'EPjFWdd5AufqSSqeM2qN1xzybapC8G4wEGGkZwyTDt1v' then coalesce(amount, 0) else 0 end) as usdc_amount
    from {{ source('SOLANA_FLIPSIDE', 'fact_transfers') }}
    where lower(tx_to) = lower('69ib85nGQS2Hzr4tQ8twbkGh76gKFUfWJFeJfQ37R3hW')
      and mint in ('So11111111111111111111111111111111111111112', 'EPjFWdd5AufqSSqeM2qN1xzybapC8G4wEGGkZwyTDt1v')
      and block_timestamp::date >= '2025-07-01'
      {% if is_incremental() %}
          and block_timestamp::date >= dateadd(day, -3, (select max(date) from {{ this }}))
      {% endif %}
    group by 1
)
, sol_prices as (
    {{ get_coingecko_metrics('solana') }}
)

select
    f.date,
    coalesce(f.sol_amount, 0) as express_relay_sol_native,
    coalesce(f.usdc_amount, 0) as express_relay_usdc,
    coalesce(f.sol_amount, 0) * coalesce(p.price, 0) + coalesce(f.usdc_amount, 0) as express_relay_fees
from fees f
left join sol_prices p on f.date = p.date
