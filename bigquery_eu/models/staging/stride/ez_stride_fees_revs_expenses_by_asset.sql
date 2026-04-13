{{ config(materialized="table", tags=["stride"]) }}

with
    daily_yield as (
        select
            date(block_timestamp) as date,
            asset,
            sum(amount) as total_staking_yield_native,
            sum(amount_usd) as total_staking_yield_usd
        from {{ source("STRIDE_NUMIA", "stride_yield") }}
        group by date, asset
    ),

    -- STRD token Utility docs: https://www.stride.zone/STRD-Token
    daily_metrics as (
        select
            date,
            asset,
            total_staking_yield_native,
            total_staking_yield_usd,
            total_staking_yield_native * 0.90 as total_supply_side_revenue_native,
            total_staking_yield_usd * 0.90 as total_supply_side_revenue_usd,
            total_staking_yield_native * 0.10 as protocol_revenue_native,
            total_staking_yield_usd * 0.10 as protocol_revenue_usd,
            total_staking_yield_native * 0.10 * 0.1975 as operating_expenses_native,
            total_staking_yield_usd * 0.10 * 0.1975 as operating_expenses_usd,
            total_staking_yield_native * 0.10 * 0.8025 as protocol_earnings_native,
            total_staking_yield_usd * 0.10 * 0.8025 as protocol_earnings_usd
        from daily_yield
    )
select
    date,
    asset,
    total_staking_yield_native,
    total_staking_yield_usd,
    total_supply_side_revenue_native,
    total_supply_side_revenue_usd,
    protocol_revenue_native,
    protocol_revenue_usd,
    operating_expenses_native,
    operating_expenses_usd,
    protocol_earnings_native,
    protocol_earnings_usd,
    sum(total_staking_yield_native) over (
        partition by asset order by date
    ) as cumulative_staking_yield_native,
    sum(total_staking_yield_usd) over (
        partition by asset order by date
    ) as cumulative_staking_yield_usd,
    sum(total_supply_side_revenue_native) over (
        partition by asset order by date
    ) as cumulative_supply_side_revenue_native,
    sum(total_supply_side_revenue_usd) over (
        partition by asset order by date
    ) as cumulative_supply_side_revenue_usd,
    sum(protocol_revenue_native) over (
        partition by asset order by date
    ) as cumulative_protocol_revenue_native,
    sum(protocol_revenue_usd) over (
        partition by asset order by date
    ) as cumulative_protocol_revenue_usd,
    sum(operating_expenses_native) over (
        partition by asset order by date
    ) as cumulative_operating_expenses_native,
    sum(operating_expenses_usd) over (
        partition by asset order by date
    ) as cumulative_operating_expenses_usd,
    sum(protocol_earnings_native) over (
        partition by asset order by date
    ) as cumulative_protocol_earnings_native,
    sum(protocol_earnings_usd) over (
        partition by asset order by date
    ) as cumulative_protocol_earnings_usd
from daily_metrics
where date < current_date()
order by date desc, asset
