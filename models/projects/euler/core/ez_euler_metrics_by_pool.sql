{{
    config(
        snowflake_warehouse="EULER", 
        materialized="table",
        database="EULER",
        schema="core",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
        alias="ez_metrics_by_pool"
    )
}}

with lending_metrics as (
    select
        date
        , chain
        , vault_address
        , name as vault_name
        , sum(total_assets_usd) as lending_deposits
        , sum(total_borrows_usd) as lending_loans
        , sum(gross_interest_usd) as lending_interest_fees
        , sum(cash_usd) as tvl
        , sum(protocol_fees_usd) as revenue
    from {{ ref("fact_euler_data_by_vault") }}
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
    , lending_metrics.lending_loans 
    , lending_metrics.lending_deposits
    , lending_metrics.tvl

    -- Fee Metrics
    , lending_metrics.lending_interest_fees
    , lending_metrics.revenue

    -- APY Metrics
    , apy_metrics.borrow_apy
    , apy_metrics.supply_apy
    , apy_metrics.borrow_apy_7d
    , apy_metrics.supply_apy_7d
    , apy_metrics.borrow_apy_30d
    , apy_metrics.supply_apy_30d

    -- Bespoke Data
    , lending_metrics.lending_loans / nullif(lending_metrics.lending_deposits, 0) as utilization_ratio
from date_spine
left join lending_metrics
    on date_spine.date = lending_metrics.date
    and date_spine.chain = lending_metrics.chain
    and date_spine.vault_address = lending_metrics.vault_address
left join apy_metrics
    on date_spine.date = apy_metrics.date
    and date_spine.chain = apy_metrics.chain
    and date_spine.vault_address = apy_metrics.vault_address
where {{ filter_null_metrics(['lending_metrics', 'apy_metrics']) }}
