{{
    config(
        snowflake_warehouse="EULER", 
        materialized="table",
        database="EULER",
        schema="core",
        tags=["ez_metrics"],
        alias="ez_metrics_by_chain"
    )
}}

with lending_metrics as (
    select
        date
        , chain
        , sum(supplied_amount_cumulative) as lending_loan_capacity
        , sum(borrow_amount_cumulative) as lending_loans
        , sum(available_amount_cumulative) as lending_deposits
        , sum(available_amount_cumulative) as tvl
        , sum(fee_amount_cumulative) as lending_fees
        , sum(interest_amount_cumulative) as lending_interest_fees
    from {{ ref("fact_euler_borrow_and_lending_metrics_by_chain") }}
    group by 1, 2
)
, apy_metrics as (
    select
        date
        , chain
        , avg(borrow_apy) as borrow_apy
        , avg(supply_apy) as supply_apy
        , avg(borrow_apy_7d) as borrow_apy_7d
        , avg(supply_apy_7d) as supply_apy_7d
        , avg(borrow_apy_30d) as borrow_apy_30d
        , avg(supply_apy_30d) as supply_apy_30d
    from {{ ref("fact_euler_apy_by_chain") }}
    group by 1, 2
)
, tvl_weighted as (
    select
        date
        , chain
        , sum(tvl) as tvl
        , sum(borrow_apy * tvl) / nullif(sum(tvl), 0) as borrow_apy_tvl_weighted
        , sum(supply_apy * tvl) / nullif(sum(tvl), 0) as supply_apy_tvl_weighted
        , sum(borrow_apy_7d * tvl) / nullif(sum(tvl), 0) as borrow_apy_7d_tvl_weighted
        , sum(supply_apy_7d * tvl) / nullif(sum(tvl), 0) as supply_apy_7d_tvl_weighted
        , sum(borrow_apy_30d * tvl) / nullif(sum(tvl), 0) as borrow_apy_30d_tvl_weighted
        , sum(supply_apy_30d * tvl) / nullif(sum(tvl), 0) as supply_apy_30d_tvl_weighted
    from {{ ref("ez_euler_metrics_by_pool") }}
    group by 1, 2
)
, date_spine as (
    SELECT
        date
        , chain
    from {{ ref("dim_date_spine") }}
    cross join (select distinct chain from lending_metrics)
    where date between (select min(date) from lending_metrics) and to_date(sysdate())
)

select
    date_spine.date
    , date_spine.chain

    -- Standardized Metrics
    , lending_metrics.lending_loan_capacity
    , lending_metrics.lending_loans
    , lending_metrics.lending_deposits
    , lending_metrics.tvl

    -- Fee Metrics
    , lending_metrics.lending_fees
    , lending_metrics.lending_interest_fees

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

from date_spine
left join lending_metrics using (date, chain)
left join apy_metrics using (date, chain)
left join tvl_weighted using (date, chain)