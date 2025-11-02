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
        tags=["ez_metrics"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with lending_metrics as (
    select
        date
        , sum(supplied_amount_cumulative) as lending_loan_capacity
        , sum(borrow_amount_cumulative) as lending_loans
        , sum(available_amount_cumulative) as lending_deposits
        , sum(available_amount_cumulative) as tvl
        , sum(fee_amount_cumulative) as lending_fees
        , sum(interest_amount_cumulative) as lending_interest_fees
    from {{ ref("fact_euler_borrow_and_lending_metrics_by_chain") }}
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
        , sum(borrow_apy * tvl) / nullif(sum(tvl), 0) as borrow_apy_tvl_weighted
        , sum(supply_apy * tvl) / nullif(sum(tvl), 0) as supply_apy_tvl_weighted
        , sum(borrow_apy_7d * tvl) / nullif(sum(tvl), 0) as borrow_apy_7d_tvl_weighted
        , sum(supply_apy_7d * tvl) / nullif(sum(tvl), 0) as supply_apy_7d_tvl_weighted
        , sum(borrow_apy_30d * tvl) / nullif(sum(tvl), 0) as borrow_apy_30d_tvl_weighted
        , sum(supply_apy_30d * tvl) / nullif(sum(tvl), 0) as supply_apy_30d_tvl_weighted
    from {{ ref("ez_euler_metrics_by_pool") }}
    group by 1
)
, market_metrics as (
    {{get_coingecko_metrics("euler")}}
)
, date_spine as (
    SELECT
        date
    from {{ ref("dim_date_spine") }}
    where date between (select min(date) from lending_metrics) and to_date(sysdate())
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
    , lending_metrics.lending_loan_capacity
    , lending_metrics.tvl
    
    -- Fee Metrics
    , lending_metrics.lending_fees
    , lending_metrics.lending_interest_fees

    -- Other Metrics
    , market_metrics.token_turnover_circulating
    , market_metrics.token_turnover_fdv

    -- Bespoke Data
    , lending_metrics.lending_loans / nullif(lending_metrics.lending_loan_capacity, 0) as utilization_ratio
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
where true
{{ ez_metrics_incremental('ds.date', backfill_date) }}
and ds.date < to_date(sysdate())