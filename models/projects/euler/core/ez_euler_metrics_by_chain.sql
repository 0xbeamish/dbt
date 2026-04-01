{{
    config(
        snowflake_warehouse="EULER", 
        materialized="table",
        database="EULER",
        schema="core",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
        alias="ez_metrics_by_chain"
    )
}}

with lending_metrics as (
    select
        date
        , chain
        , sum(total_assets_usd) as lending_deposits
        , sum(total_borrows_usd) as lending_loans
        , sum(gross_interest_usd) as lending_interest_fees
        , sum(cash_usd) as tvl
        , sum(protocol_fees_usd) as revenue
    from {{ ref("fact_euler_data_by_vault") }}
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
    , lending_metrics.lending_loans
    , lending_metrics.lending_deposits
    , lending_metrics.tvl

    -- Fee Metrics
    , lending_metrics.lending_interest_fees
    , lending_metrics.lending_interest_fees as fees

    -- Revenue Metrics
    , lending_metrics.revenue

    -- Bespoke Data
    , lending_metrics.lending_loans / nullif(lending_metrics.lending_deposits, 0) as utilization_ratio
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