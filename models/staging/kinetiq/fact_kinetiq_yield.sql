{{ config(
    materialized="table",
    snowflake_warehouse="KINETIQ"
) }}

with daily as (
    select
        event_date,
        coalesce(running_tvl_tokens_hype, 0) as running_tvl_tokens_hype,
        coalesce(
            case
                when hype_price > 0 and khype_price > 0 then khype_price / hype_price
                else 1
            end,
            1
        ) as hype_to_khype_exchange_rate,
        coalesce(khype_price, 0) as khype_price
    from {{ ref('fact_kinetiq_daily_metrics') }}
    where event_date is not null
      and event_date < to_date(sysdate())
),
calculated as (
    select
        event_date,
        running_tvl_tokens_hype,
        hype_to_khype_exchange_rate,
        hype_to_khype_exchange_rate - 1 as exchange_rate_delta,
        running_tvl_tokens_hype * (hype_to_khype_exchange_rate - 1) as yield_tokens,
        running_tvl_tokens_hype * (hype_to_khype_exchange_rate - 1) * khype_price as yield_usd
    from daily
),
final as (
    select
        event_date,
        running_tvl_tokens_hype,
        hype_to_khype_exchange_rate,
        exchange_rate_delta,
        yield_tokens,
        yield_usd,
        sum(yield_tokens) over (
            order by event_date
            rows between unbounded preceding and current row
        ) as cumulative_yield_tokens,
        sum(yield_usd) over (
            order by event_date
            rows between unbounded preceding and current row
        ) as cumulative_yield_usd
    from calculated
)

select
    event_date,
    running_tvl_tokens_hype,
    hype_to_khype_exchange_rate,
    exchange_rate_delta,
    yield_tokens,
    yield_usd,
    cumulative_yield_tokens,
    cumulative_yield_usd
from final
order by event_date

