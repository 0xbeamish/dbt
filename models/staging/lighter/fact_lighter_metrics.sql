{{ config(
    materialized="table",
    snowflake_warehouse="LIGHTER"
) }}


with date_spine as (
    SELECT date
    FROM {{ ref("dim_date_spine") }}
    WHERE date >= '2025-01-17' AND date < to_date(sysdate())
)
, tvl_data as (
    SELECT date,
    deposit,
    withdrawal,
    tvl
    FROM {{ ref("fact_lighter_tvl_data") }}
)
, oi_data as (
    SELECT date,
    SUM(oi_notional_value) as oi_notional_value,
    SUM(daily_trades) as daily_trades,
    SUM(daily_volume) as daily_volume,
    COUNT(DISTINCT symbol) as market_count
    FROM {{ ref("fact_lighter_oi_data") }}
    WHERE date >= '2025-09-08'
    GROUP BY date
)
, daily_stats_data as (
    SELECT 
    date, 
    SUM(trade_count) as trade_count, 
    SUM(volume) as volume
    FROM {{ ref("fact_lighter_daily_stats") }}
    GROUP BY date
),
depositors_data as (
    SELECT 
    date, 
    SUM(new_users) as distinct_depositor
    FROM {{ ref("fact_lighter_depositors") }}
    GROUP BY date
),
volume_data as (
    SELECT 
    date, 
    SUM(perp_volume) as perp_volume
    FROM {{ ref("fact_lighter_volume") }}
    GROUP BY date
),
revenue_data as (
    SELECT
        date,
        maker_fee,
        taker_fee,
        liquidation_fee,
        transfer_fee,
        withdraw_fee,
        total_fees
    FROM {{ ref("fact_lighter_revenue") }}
),
dau_data as (
    SELECT
        date,
        perp_dau
    FROM {{ ref("fact_lighter_dau") }}
)
SELECT
    ds.date,
    tvl_data.deposit,
    tvl_data.withdrawal,
    tvl_data.tvl,
    depositors_data.distinct_depositor,
    oi_data.oi_notional_value,
    daily_stats_data.trade_count,
    oi_data.market_count,
    coalesce(volume_data.perp_volume, daily_stats_data.volume) as volume,
    revenue_data.total_fees as fees,
    revenue_data.total_fees as revenue,
    revenue_data.maker_fee,
    revenue_data.taker_fee,
    revenue_data.liquidation_fee,
    revenue_data.transfer_fee,
    revenue_data.withdraw_fee,
    dau_data.perp_dau
FROM date_spine ds
LEFT JOIN oi_data USING (date)
LEFT JOIN tvl_data USING (date)
LEFT JOIN daily_stats_data USING (date)
LEFT JOIN depositors_data USING (date)
LEFT JOIN volume_data USING (date)
LEFT JOIN revenue_data USING (date)
LEFT JOIN dau_data USING (date)