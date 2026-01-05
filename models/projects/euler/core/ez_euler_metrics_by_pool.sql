{{
    config(
        snowflake_warehouse="EULER", 
        materialized="table",
        database="EULER",
        schema="core",
        tags=["ez_metrics"],
        alias="ez_metrics_by_pool"
    )
}}

with lending_metrics as (
    select
        date
        , chain
        , vault_address
        , name as vault_name
        , SUM(total_supply_usd + total_borrows_usd) as lending_loan_capacity
        , SUM(total_borrows_usd) as lending_loans
        , SUM(total_supply_usd) as lending_deposits
        , SUM(total_supply_usd) as tvl
        , SUM(total_fees_usd) as lending_fees
        , SUM(gross_interest_usd) as lending_interest_fees
    from {{ ref("fact_euler_ethereum_rpc_data") }} -- Change this
    group by 1, 2, 3, 4
)
, apy_metrics as (
    select
        date
        , chain
        , vault_address
        , borrow_apy
        , supply_apy
        , borrow_apy_7d
        , supply_apy_7d
        , borrow_apy_30d
        , supply_apy_30d
    from {{ ref("fact_euler_apy_by_chain") }}
)
, date_spine as (
    SELECT
        date
        , chain
        , vault_address
    from {{ ref("dim_date_spine") }}
    cross join (select distinct chain, vault_address from lending_metrics)
    where date between (select min(date) from lending_metrics) and to_date(sysdate())
)

select
    date_spine.date
    , date_spine.chain
    , date_spine.vault_address
    , lending_metrics.vault_name

    -- Standardized Metrics
    , lending_metrics.lending_loan_capacity
    , lending_metrics.lending_loans 
    , lending_metrics.lending_deposits
    , lending_metrics.tvl

    -- Fee Metrics
    , lending_metrics.lending_fees
    , lending_metrics.lending_interest_fees

    -- APY Metrics
    , apy_metrics.borrow_apy
    , apy_metrics.supply_apy
    , apy_metrics.borrow_apy_7d
    , apy_metrics.supply_apy_7d
    , apy_metrics.borrow_apy_30d
    , apy_metrics.supply_apy_30d

    -- Bespoke Data
    , lending_metrics.lending_loans / nullif(lending_metrics.lending_loan_capacity, 0) as utilization_ratio
from date_spine
left join lending_metrics using (date, chain, vault_address)
left join apy_metrics using (date, chain, vault_address)
