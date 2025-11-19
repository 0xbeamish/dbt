
{{ config(
    materialized="table",
    snowflake_warehouse="KINETIQ"
) }}

with flows as (
    select *
    from {{ ref('fact_kinetiq_tvl') }}
),
staking_daily as (
    select
        event_date,
        sum(flow_tokens) as staking_tokens
    from flows
    where flow_type = 'stake'
    group by 1
),
withdrawal_daily as (
    select
        event_date,
        sum(flow_tokens) as withdrawal_tokens,
        sum(case when is_fee_base_manager then flow_tokens else 0 end) as withdrawal_tokens_fee_base
    from flows
    where flow_type = 'withdraw'
    group by 1
),
prices_hype as (
    select
        date(timestamp) as price_date,
        price
    from {{ source('DUNE_PRICES', 'day') }}
    where blockchain = 'hyperevm'
      and contract_address_hex = '0x0000000000000000000000000000000000000000'
),
prices_khype as (
    select
        date(timestamp) as price_date,
        price
    from {{ source('DUNE_PRICES', 'day') }}
    where blockchain = 'hyperevm'
      and lower(contract_address_varchar) = '0xfd739d4e423301ce9385c1fb8850539d657c296d'
),
daily_combined as (
    select
        coalesce(s.event_date, w.event_date) as event_date,
        coalesce(s.staking_tokens, 0) as staking_tokens,
        coalesce(w.withdrawal_tokens, 0) as withdrawal_tokens,
        coalesce(w.withdrawal_tokens_fee_base, 0) as withdrawal_tokens_fee_base,
        coalesce(ph.price, 0) as hype_price,
        coalesce(pk.price, 0) as khype_price
    from staking_daily s
    full outer join withdrawal_daily w
        on s.event_date = w.event_date
    left join prices_hype ph
        on coalesce(s.event_date, w.event_date) = ph.price_date
    left join prices_khype pk
        on coalesce(s.event_date, w.event_date) = pk.price_date
),
default_prices as (
    select
        event_date,
        staking_tokens,
        withdrawal_tokens,
        withdrawal_tokens_fee_base,
        coalesce(
            nullif(hype_price, 0),
            last_value(nullif(hype_price, 0)) ignore nulls over (
                order by event_date rows between unbounded preceding and current row
            )
        ) as hype_price,
        coalesce(
            nullif(khype_price, 0),
            last_value(nullif(khype_price, 0)) ignore nulls over (
                order by event_date rows between unbounded preceding and current row
            )
        ) as khype_price
    from daily_combined
),
final as (
    select
        dp.event_date,
        dp.hype_price,
        dp.khype_price,
        coalesce(nullif(dp.khype_price, 0), dp.hype_price) as effective_khype_price,
        case
            when dp.khype_price > 0 then dp.hype_price / dp.khype_price
            else 1
        end as hype_to_khype_exchange_rate,
        dp.staking_tokens,
        dp.staking_tokens * dp.hype_price as staking_usd,
        dp.withdrawal_tokens,
        dp.withdrawal_tokens * dp.hype_price as withdrawal_usd,
        dp.withdrawal_tokens_fee_base,
        dp.withdrawal_tokens_fee_base * dp.hype_price as withdrawal_usd_fee_base,
        dp.withdrawal_tokens_fee_base * 0.001 as daily_fee_tokens,
        dp.withdrawal_tokens_fee_base * 0.001
            * coalesce(nullif(dp.khype_price, 0), dp.hype_price) as daily_fee_usd,
        sum(dp.staking_tokens) over (order by dp.event_date) as running_staking_tokens,
        sum(dp.staking_tokens * dp.hype_price) over (order by dp.event_date) as running_staking_usd,
        sum(dp.withdrawal_tokens) over (order by dp.event_date) as running_withdrawal_tokens,
        sum(dp.withdrawal_tokens * dp.hype_price) over (order by dp.event_date) as running_withdrawal_usd,
        sum(dp.withdrawal_tokens_fee_base * 0.001) over (order by dp.event_date) as running_fee_tokens,
        sum(
            dp.withdrawal_tokens_fee_base * 0.001
            * coalesce(nullif(dp.khype_price, 0), dp.hype_price)
        ) over (order by dp.event_date) as running_fee_usd,
        sum(dp.staking_tokens - dp.withdrawal_tokens) over (order by dp.event_date) as running_tvl_tokens_hype,
        sum(
            (dp.staking_tokens * dp.hype_price) - (dp.withdrawal_tokens * dp.hype_price)
        ) over (order by dp.event_date) as running_tvl_usd_cost_basis
    from default_prices dp
    where dp.event_date is not null
      and dp.event_date < to_date(sysdate())
)

select
    event_date,
    hype_price,
    khype_price,
    effective_khype_price,
    staking_tokens,
    staking_usd,
    withdrawal_tokens,
    withdrawal_usd,
    withdrawal_tokens_fee_base,
    withdrawal_usd_fee_base,
    daily_fee_tokens,
    daily_fee_usd,
    running_staking_tokens,
    running_staking_usd,
    running_withdrawal_tokens,
    running_withdrawal_usd,
    running_fee_tokens,
    running_fee_usd,
    running_tvl_tokens_hype,
    running_tvl_tokens_hype * hype_price as running_tvl_usd_hype,
    running_tvl_tokens_hype * hype_to_khype_exchange_rate as running_tvl_tokens_khype,
    running_tvl_usd_cost_basis,
    running_tvl_tokens_hype * hype_to_khype_exchange_rate * effective_khype_price as running_tvl_usd_khype
from final
order by event_date
