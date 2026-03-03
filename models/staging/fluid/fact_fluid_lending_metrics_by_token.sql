{{
    config(
        materialized="table",
        snowflake_warehouse="FLUID"
    )
}}

/*
    Fluid Lending — Daily Metrics by Token

    Computes daily lending metrics for each token on each chain from
    fact_fluid_raw_lending_data (Dagster RPC extraction of Fluid's
    LiquidityResolver contract).

    Key output columns:

    interest_fees (line ~42):
      Total daily borrower interest, estimated from a single daily snapshot:
        outstanding_borrow_in_tokens * (annual_borrow_rate / 10000) / 365
      This is an approximation — rates change intraday, so actual accrued
      interest may differ by ~10-15% vs event-based methods (e.g. DeFiLlama).
      borrow_exchange_price converts raw interest units to token-denominated.
      scaling_factor handles token decimals (varies by token).

    lending_protocol_revenue (line ~64):
      Protocol's actual cut of interest, measured via on-chain revenue_accumulator.
      Delta between today's and yesterday's accumulator value, converted to USD.
      This is more accurate than the rate-based estimate because the accumulator
      reflects real on-chain state changes. Clipped to >= 0 (negative deltas can
      occur from accumulator resets or rounding).

    lending_protocol_revenue_rate_based (line ~44):
      Alternative rate-based estimate of protocol revenue:
        interest_fees * fee_bps / 10000
      where fee_bps is the protocol's take rate in basis points.
      Used as a cross-check; not consumed by ez_fluid_metrics.

    borrow_interest_a / borrow_interest_b (lines ~38-39):
      Experimental interest calculations, not consumed downstream.

    Price joins:
      p: standard token price lookup by contract_address
      p_native: fallback for native ETH (0xEeee... sentinel) using zero-address price

    Chains: Ethereum, Arbitrum, Base, Polygon, Plasma
    Grain: one row per (date, chain, token_address)
*/

{% set fluid_chains = ['arbitrum', 'base', 'ethereum', 'plasma', 'polygon'] %}

with prices as (
    {{ get_daily_token_prices_for_multiple_chains(fluid_chains) }}
)

, base_metrics as (
    select
        l.date
        , l.chain
        , borrow_rate
        , supply_rate
        , fee as fee_bps
        , supply_raw_interest
        , supply_interest_free
        , supply_exchange_price
        , borrow_raw_interest
        , borrow_interest_free
        , borrow_exchange_price
        , token_address as token_address
        , coalesce(p.symbol, p_native.symbol) as token_symbol
        , coalesce(p.price, p_native.price) as token_price
        , coalesce(p.decimals, p_native.decimals) as token_decimals
        , total_supply as total_supply_raw
        , total_supply / power(10, token_decimals) as total_supply_native
        , total_supply / power(10, token_decimals) * token_price as total_supply
        , total_borrow as total_borrow_raw
        , total_borrow / power(10, token_decimals) as total_borrow_native
        , total_borrow / power(10, token_decimals) * token_price as total_borrow
        , revenue as revenue_accumulator
        , borrow_raw_interest / power(10, token_decimals) * token_price as borrow_interest_a
        , total_borrow * borrow_rate / power(10, token_decimals) * token_price as borrow_interest_b
        , scaling_factor
        , (borrow_raw_interest * borrow_exchange_price / pow(10, 18)) *
        (borrow_rate / 10000.0) / 365 / pow(10, scaling_factor) as interest_fees
        , (borrow_raw_interest * borrow_exchange_price / pow(10, 18)) *
        (borrow_rate / 10000.0) / 365 / pow(10, scaling_factor) * fee / 10000.0 as lending_protocol_revenue_rate_based
        , lag(revenue) over (
            partition by l.chain, token_address
            order by l.date
        ) as prev_revenue_accumulator
    from
        {{ ref("fact_fluid_raw_lending_data") }} l
    left join prices p on l.chain = p.chain and lower(l.token_address) = lower(p.contract_address) and p.date = l.date
    left join prices p_native on
        l.chain = p_native.chain
        and lower(l.token_address) = lower('0xEeeeeEeeeEeEeeEeEeEeeEEEeeeeEeeeeeeeEEeE')
        and p_native.contract_address = '0x0000000000000000000000000000000000000000'
        and p_native.date = l.date
)

select
    *
    , greatest(
        (revenue_accumulator - coalesce(prev_revenue_accumulator, revenue_accumulator))
        / power(10, token_decimals) * token_price
    , 0) as lending_protocol_revenue
from base_metrics
