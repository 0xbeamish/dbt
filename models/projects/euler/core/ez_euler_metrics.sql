{{
    config(
        materialized="incremental",
        snowflake_warehouse="EULER",
        database="euler",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with lending_metrics as (
    select
        date
        , sum(total_assets_usd) as lending_deposits
        , sum(total_borrows_usd) as lending_loans
        , sum(gross_interest_usd) as lending_interest_fees
        , sum(cash_usd) as tvl
        , sum(protocol_fees_usd) as revenue
    from {{ ref("fact_euler_data_by_vault") }}
    group by 1
)
, apy_metrics as (
    select
        date
        , avg(borrow_apy) as borrow_apy
        , avg(supply_apy) as supply_apy
        , avg(borrow_apy_7d) as borrow_apy_7d
        , avg(supply_apy_7d) as supply_apy_7d
        , avg(borrow_apy_30d) as borrow_apy_30d
        , avg(supply_apy_30d) as supply_apy_30d
    from {{ ref("fact_euler_apy_by_chain") }}
    group by 1
)
, tvl_weighted as (
    select
        date
        , sum(tvl) as tvl
        , sum(coalesce(borrow_apy, 0) * coalesce(tvl, 0)) / nullif(sum(tvl), 0) as borrow_apy_tvl_weighted
        , sum(coalesce(supply_apy, 0) * coalesce(tvl, 0)) / nullif(sum(tvl), 0) as supply_apy_tvl_weighted
        , sum(coalesce(borrow_apy_7d, 0) * coalesce(tvl, 0)) / nullif(sum(tvl), 0) as borrow_apy_7d_tvl_weighted
        , sum(coalesce(supply_apy_7d, 0) * coalesce(tvl, 0)) / nullif(sum(tvl), 0) as supply_apy_7d_tvl_weighted
        , sum(coalesce(borrow_apy_30d, 0) * coalesce(tvl, 0)) / nullif(sum(tvl), 0) as borrow_apy_30d_tvl_weighted
        , sum(coalesce(supply_apy_30d, 0) * coalesce(tvl, 0)) / nullif(sum(tvl), 0) as supply_apy_30d_tvl_weighted
    from {{ ref("ez_euler_metrics_by_pool") }}
    group by 1
)
, market_metrics as (
    {{get_coingecko_metrics("euler")}}
)
, treasury_data as (
    select
        date,
        sum(balance) as treasury
        , sum(case when lower(CONTRACT_ADDRESS) = lower('0xd9Fcd98c322942075A5C3860693e9f4f03AAE07b') then balance
            end) as own_token_treasury
        , sum(case when lower(CONTRACT_ADDRESS) = lower('0xd9Fcd98c322942075A5C3860693e9f4f03AAE07b') then balance_native
            end) as own_token_treasury_native
        , sum(case when lower(CONTRACT_ADDRESS) <> lower('0xd9Fcd98c322942075A5C3860693e9f4f03AAE07b') then balance
            end) as net_treasury
    from {{ ref('fact_euler_treasury_balances') }}
    group by 1
)
, token_incentives as (
    select
        date
        , sum(token_incentives) as token_incentives
    from {{ ref("fact_euler_token_incentives") }}
    group by 1
)
, buybacks as (
    select
        date
        , sum(buybacks) as buybacks
        , sum(buybacks_native) as buybacks_native
    from {{ ref("fact_euler_buybacks") }}
    group by 1
)
, date_spine as (
    {{ custom_date_spine(ctes_list=['lending_metrics', 'market_metrics', 'token_incentives', 'treasury_data']) }}
)
select
    ds.date

    -- Standardized Metrics
    , market_metrics.price as price
    , market_metrics.market_cap as market_cap
    , market_metrics.fdmc as fdmc
    , market_metrics.token_volume as token_volume

    -- Lending Metrics
    , lending_metrics.lending_deposits
    , lending_metrics.lending_loans
    , lending_metrics.tvl

    -- Fee Metrics
    , lending_metrics.lending_interest_fees
    , lending_metrics.lending_interest_fees as fees

    -- Revenue Metrics
    , lending_metrics.revenue
    , token_incentives.token_incentives
    , buybacks.buybacks
    , buybacks.buybacks_native
    , coalesce(token_incentives.token_incentives, 0) + coalesce(buybacks.buybacks, 0) as expenses
    , coalesce(lending_metrics.revenue, 0) - coalesce(token_incentives.token_incentives, 0) - coalesce(buybacks.buybacks, 0) as earnings

    -- Treasury
    , treasury_data.treasury
    , treasury_data.own_token_treasury
    , treasury_data.own_token_treasury_native
    , treasury_data.net_treasury

    -- Other Metrics
    , market_metrics.token_turnover_circulating
    , market_metrics.token_turnover_fdv

    -- Bespoke Data
    , coalesce(lending_metrics.lending_loans, 0) / nullif(lending_metrics.lending_deposits, 0) as utilization_ratio
    , apy_metrics.borrow_apy
    , apy_metrics.supply_apy
    , apy_metrics.borrow_apy_7d
    , apy_metrics.supply_apy_7d
    , apy_metrics.borrow_apy_30d
    , apy_metrics.supply_apy_30d
    , tvl_weighted.borrow_apy_tvl_weighted
    , tvl_weighted.supply_apy_tvl_weighted
    , tvl_weighted.borrow_apy_7d_tvl_weighted
    , tvl_weighted.supply_apy_7d_tvl_weighted
    , tvl_weighted.borrow_apy_30d_tvl_weighted
    , tvl_weighted.supply_apy_30d_tvl_weighted

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine ds
left join lending_metrics using (date)
left join market_metrics using (date)
left join apy_metrics using (date)
left join tvl_weighted using (date)
left join treasury_data using (date)
left join token_incentives using (date)
left join buybacks using (date)
where true
{{ ez_metrics_incremental('ds.date', backfill_date) }}
and ds.date < to_date(sysdate())
