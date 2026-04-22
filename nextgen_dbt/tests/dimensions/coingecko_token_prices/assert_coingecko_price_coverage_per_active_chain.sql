{{ config(severity='warn') }}

-- Layer A.3 — every active non-testnet EVM chain that declares a `gas_token_coingecko_id`
-- should have an observation for price_date = yesterday. Warn (not error) because during
-- early-morning UTC runs the upstream extraction for yesterday may not be fully present yet,
-- and that's ok; blocking the build on a transient would be worse than flagging. Escalate
-- to `error` once the data SLA is enforced upstream.

with active_chains as (
    select
        chain,
        gas_token_coingecko_id
    from {{ ref('gold_chains_metadata') }}
    where is_current = true
      and is_active = true
      and is_testnet = false
      and gas_token_coingecko_id is not null
),
latest_prices as (
    select coingecko_token_id
    from {{ ref('gold_coingecko_daily_token_observations') }}
    where price_date = current_date - 1
)
select
    c.chain,
    c.gas_token_coingecko_id
from active_chains c
left join latest_prices p
    on c.gas_token_coingecko_id = p.coingecko_token_id
where p.coingecko_token_id is null
