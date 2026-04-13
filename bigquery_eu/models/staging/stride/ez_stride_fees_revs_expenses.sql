{{ config(materialized="table", tags=["stride"]) }}

with
    daily_yield as (
        select date(block_timestamp) as date, sum(amount_usd) as total_staking_yield_usd
        from {{ source("STRIDE_NUMIA", "stride_yield") }}
        group by date
    ),

    -- STRD token Utility docs: https://www.stride.zone/STRD-Token
    daily_metrics as (
        select
            date,
            total_staking_yield_usd,
            total_staking_yield_usd * 0.90 as total_supply_side_revenue_usd,
            total_staking_yield_usd * 0.10 as protocol_revenue_usd,
            total_staking_yield_usd * 0.10 * 0.1975 as operating_expenses_usd,
            total_staking_yield_usd * 0.10 * 0.8025 as protocol_earnings_usd
        from daily_yield
    )
select
    date,
    total_staking_yield_usd,
    total_supply_side_revenue_usd,
    protocol_revenue_usd,
    operating_expenses_usd,
    protocol_earnings_usd,
    sum(total_staking_yield_usd) over (order by date) as cumulative_staking_yield_usd,
    sum(total_supply_side_revenue_usd) over (
        order by date
    ) as cumulative_supply_side_revenue_usd,
    sum(protocol_revenue_usd) over (order by date) as cumulative_protocol_revenue_usd,
    sum(operating_expenses_usd) over (
        order by date
    ) as cumulative_operating_expenses_usd,
    sum(protocol_earnings_usd) over (order by date) as cumulative_protocol_earnings_usd
from daily_metrics
where date < current_date()
order by date desc
